#pragma once

#import <AppKit/AppKit.h>
#include "pluginterfaces/base/ibstream.h"
#include "pluginterfaces/base/ipluginbase.h"
#include "pluginterfaces/gui/iplugview.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivsteditcontroller.h"
#include "pluginterfaces/vst/ivsthostapplication.h"
#include "pluginterfaces/vst/ivstmessage.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <limits>
#include <map>
#include <mutex>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace AuditHost {
using namespace Steinberg;
using namespace Steinberg::Vst;

inline void require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

template<class I, const char* identity> class HostObject : public I {
    std::atomic<uint32> references{1};
protected:
    virtual ~HostObject() = default;
public:
    tresult PLUGIN_API queryInterface(const TUID requested, void** result) override {
        if (!result) return kInvalidArgument;
        *result = nullptr;
        // A host object exposes its declared VST3 interface and FUnknown. Successful queries return
        // a retained interface pointer.
        if (memcmp(requested, identity, 16) && memcmp(requested, FUnknown_iid, 16)) return kNoInterface;
        *result = static_cast<I*>(this);
        addRef();
        return kResultOk;
    }
    uint32 PLUGIN_API addRef() override { return ++references; }
    uint32 PLUGIN_API release() override {
        auto left = --references;
        if (!left) delete this;
        return left;
    }
};

template<class I> IPtr<I> query(FUnknown* object, const TUID id) {
    I* result = nullptr;
    if (object) object->queryInterface(id, reinterpret_cast<void**>(&result));
    return IPtr<I>::adopt(result);
}

class MemoryStream final : public HostObject<IBStream, IBStream_iid> {
    size_t offset = 0;
    static constexpr size_t limit = 128 * 1024 * 1024;
public:
    NSMutableData* bytes;
    MemoryStream(NSData* data = nil) : bytes(data ? [data mutableCopy] : [NSMutableData data]) {}
    tresult PLUGIN_API read(void* destination, int32 count, int32* amount) override {
        if (count < 0 || (!destination && count > 0)) return kInvalidArgument;
        auto num = std::min<size_t>(count, offset < bytes.length ? bytes.length - offset : 0);
        if (num) memcpy(destination, static_cast<const uint8_t*>(bytes.bytes) + offset, num);
        offset += num;
        if (amount) *amount = static_cast<int32>(num);
        return num > 0 || count == 0 ? kResultOk : kResultFalse;
    }
    tresult PLUGIN_API write(void* source, int32 count, int32* amount) override {
        if (count < 0 || (!source && count > 0) || size_t(count) > limit - offset) return kInvalidArgument;
        if (offset + count > bytes.length) [bytes setLength:offset + count];
        if (count) memcpy(static_cast<uint8_t*>(bytes.mutableBytes) + offset, source, count);
        offset += count;
        if (amount) *amount = count;
        return kResultOk;
    }
    tresult PLUGIN_API seek(int64 pos, int32 mode, int64* result) override {
        const int64 base = mode == kIBSeekSet ? 0 : mode == kIBSeekCur ? offset : mode == kIBSeekEnd ? bytes.length : -1;
        if (base < 0 || base > int64(limit) || pos < -base || pos > int64(limit) - base) return kInvalidArgument;
        offset = size_t(base + pos);
        if (result) *result = offset;
        return kResultOk;
    }
    tresult PLUGIN_API tell(int64* pos) override { if (!pos) return kInvalidArgument; *pos = offset; return kResultOk; }
};

class Attributes final : public HostObject<IAttributeList, IAttributeList_iid> {
    NSMutableDictionary* values = [NSMutableDictionary dictionary];
public:
    tresult PLUGIN_API setInt(AttrID key, int64 value) override { values[@(key)] = @(value); return kResultOk; }
    tresult PLUGIN_API getInt(AttrID key, int64& value) override {
        NSNumber* n = values[@(key)]; if (![n isKindOfClass:NSNumber.class]) return kResultFalse;
        value = n.longLongValue; return kResultOk;
    }
    tresult PLUGIN_API setFloat(AttrID key, double value) override { values[@(key)] = @(value); return kResultOk; }
    tresult PLUGIN_API getFloat(AttrID key, double& value) override {
        NSNumber* n = values[@(key)]; if (![n isKindOfClass:NSNumber.class]) return kResultFalse;
        value = n.doubleValue; return kResultOk;
    }
    tresult PLUGIN_API setString(AttrID key, const TChar* value) override {
        if (!value) return kInvalidArgument;
        values[@(key)] = [NSString stringWithCharacters:reinterpret_cast<const unichar*>(value) length:std::char_traits<TChar>::length(value)];
        return kResultOk;
    }
    tresult PLUGIN_API getString(AttrID key, TChar* destination, uint32 bytes) override {
        NSString* s = values[@(key)];
        if (![s isKindOfClass:NSString.class] || !destination || bytes < 2) return kResultFalse;
        size_t n = std::min<size_t>(s.length, bytes / 2 - 1);
        [s getCharacters:reinterpret_cast<unichar*>(destination) range:NSMakeRange(0, n)]; destination[n] = 0;
        return kResultOk;
    }
    tresult PLUGIN_API setBinary(AttrID key, const void* data, uint32 size) override {
        values[@(key)] = [NSData dataWithBytes:data length:size]; return kResultOk;
    }
    tresult PLUGIN_API getBinary(AttrID key, const void*& data, uint32& size) override {
        NSData* value = values[@(key)]; if (![value isKindOfClass:NSData.class]) return kResultFalse;
        data = value.bytes; size = static_cast<uint32>(value.length); return kResultOk;
    }
};

class Message final : public HostObject<IMessage, IMessage_iid> {
    std::string name;
    IPtr<Attributes> attributes = IPtr<Attributes>::adopt(new Attributes);
public:
    FIDString PLUGIN_API getMessageID() override { return name.c_str(); }
    void PLUGIN_API setMessageID(FIDString id) override { name = id ? id : ""; }
    IAttributeList* PLUGIN_API getAttributes() override { return attributes.get(); }
};

class Context final : public HostObject<IHostApplication, IHostApplication_iid> {
public:
    tresult PLUGIN_API getName(String128 name) override {
        const char16_t text[] = u"AUdit";
        memcpy(name, text, sizeof(text)); return kResultOk;
    }
    tresult PLUGIN_API createInstance(TUID cls, TUID id, void** result) override {
        if (!result) return kInvalidArgument;
        *result = nullptr;
        FUnknown* object = nullptr;
        if (!memcmp(cls, IMessage_iid, 16)) object = new Message;
        else if (!memcmp(cls, IAttributeList_iid, 16)) object = new Attributes;
        if (!object) return kNoInterface;
        auto status = object->queryInterface(id, result);
        object->release();
        return status;
    }
};

class EditHandler final : public HostObject<IComponentHandler, IComponentHandler_iid> {
public:
private:
    mutable std::mutex guard;
    std::map<ParamID, ParamValue> changed;
public:
    std::atomic<uint64_t> revision{0};
    std::map<ParamID, ParamValue> snapshot() const {
        std::lock_guard<std::mutex> lock(guard);
        return changed;
    }
    tresult PLUGIN_API beginEdit(ParamID) override { return kResultOk; }
    tresult PLUGIN_API performEdit(ParamID id, ParamValue value) override {
        if (!std::isfinite(value)) return kInvalidArgument;
        std::lock_guard<std::mutex> lock(guard);
        changed[id] = std::clamp(value, 0.0, 1.0);
        revision.fetch_add(1, std::memory_order_release);
        return kResultOk;
    }
    tresult PLUGIN_API endEdit(ParamID) override { return kResultOk; }
    tresult PLUGIN_API restartComponent(int32) override { return kNotImplemented; }
};

class ParameterPoint final : public HostObject<IParamValueQueue, IParamValueQueue_iid> {
public:
    ParamID id;
    std::vector<std::pair<int32, ParamValue>> entries;
    explicit ParameterPoint(ParamID id) : id(id) {}
    ParameterPoint(ParamID id, ParamValue value) : id(id), entries{{0, value}} {}
    ParamID PLUGIN_API getParameterId() override { return id; }
    int32 PLUGIN_API getPointCount() override { return static_cast<int32>(entries.size()); }
    tresult PLUGIN_API getPoint(int32 index, int32& sample, ParamValue& out) override {
        if (index < 0 || size_t(index) >= entries.size()) return kInvalidArgument;
        sample = entries[index].first; out = entries[index].second; return kResultOk;
    }
    tresult PLUGIN_API addPoint(int32 sample, ParamValue value, int32& index) override {
        index = static_cast<int32>(entries.size());
        entries.emplace_back(sample, value);
        return kResultOk;
    }
};

class Changes final : public HostObject<IParameterChanges, IParameterChanges_iid> {
    std::vector<IPtr<ParameterPoint>> points;
public:
    Changes() = default;
    void clear() { points.clear(); }
    explicit Changes(const std::map<ParamID, ParamValue>& values) {
        for (const auto& [id, value] : values) points.push_back(IPtr<ParameterPoint>::adopt(new ParameterPoint(id, value)));
    }
    int32 PLUGIN_API getParameterCount() override { return static_cast<int32>(points.size()); }
    IParamValueQueue* PLUGIN_API getParameterData(int32 index) override {
        return index >= 0 && size_t(index) < points.size() ? points[index].get() : nullptr;
    }
    IParamValueQueue* PLUGIN_API addParameterData(const ParamID& id, int32& index) override {
        for (size_t i = 0; i < points.size(); ++i) {
            if (points[i]->id == id) { index = static_cast<int32>(i); return points[i].get(); }
        }
        index = static_cast<int32>(points.size());
        points.push_back(IPtr<ParameterPoint>::adopt(new ParameterPoint(id)));
        return points.back().get();
    }
};
}
