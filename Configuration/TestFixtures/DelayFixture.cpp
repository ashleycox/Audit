// Test-only VST3 module. These effects run in the real worker, with no
// installation or user presets. The app does not embed this bundle.
#include "pluginterfaces/base/ibstream.h"
#include "pluginterfaces/base/ipluginbase.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include <array>
#include <atomic>
#include <cmath>
#include <cstring>
#include <iterator>

using namespace Steinberg;
using namespace Steinberg::Vst;

namespace {
enum class Effect { echo, interrupted, latency, gain, amp };
struct Entry {
    TUID id;
    const char* name;
    Effect effect;
};
constexpr Entry entries[] = {
    {"AUdit Test Echo", "Test echo", Effect::echo},
    {"AUdit Test Fail", "Interrupted effect", Effect::interrupted},
    {"AUdit Test Wait", "Reported latency", Effect::latency},
    {"AUdit Test Gain", "Test gain", Effect::gain},
    {"AUdit Test Amp", "Test amp", Effect::amp},
};

class Processor final : public IComponent, public IAudioProcessor {
    const Effect effect;
    // Zero is deliberately silent. Losing the saved level cannot produce
    // the expected waveform by restoring a fresh instance with defaults.
    uint8 level = 0;
    float drive = 0;
    bool hasLevel() const { return effect == Effect::gain || effect == Effect::amp; }
    std::atomic<uint32> references{1};
    static constexpr int length = 317;
    std::array<std::array<float, length>, 2> history{};
    int cursor = 0;
    int channels = 2;
    bool processed = false;
public:
    explicit Processor(Effect effect) : effect(effect) {}
    tresult queryInterface(const TUID iid, void** object) override {
        if (!object) return kInvalidArgument;
        *object = nullptr;
        if (!memcmp(iid, FUnknown_iid, 16) || !memcmp(iid, IComponent_iid, 16))
            *object = static_cast<IComponent*>(this);
        else if (!memcmp(iid, IAudioProcessor_iid, 16))
            *object = static_cast<IAudioProcessor*>(this);
        else return kNoInterface;
        addRef();
        return kResultOk;
    }
    uint32 addRef() override { return ++references; }
    uint32 release() override {
        const auto left = --references;
        if (!left) delete this;
        return left;
    }
    tresult initialize(FUnknown*) override { return kResultOk; }
    tresult terminate() override { return kResultOk; }
    tresult getControllerClassId(TUID) override { return kResultFalse; }
    tresult setIoMode(IoMode) override { return kResultOk; }
    int32 getBusCount(MediaType type, BusDirection) override { return type == kAudio ? 1 : 0; }
    tresult getBusInfo(MediaType type, BusDirection dir, int32 index, BusInfo& info) override {
        if (type != kAudio || index != 0) return kInvalidArgument;
        info = {};
        info.mediaType = type;
        info.direction = dir;
        info.channelCount = channels;
        info.busType = kMain;
        info.flags = BusInfo::kDefaultActive;
        return kResultOk;
    }
    tresult getRoutingInfo(RoutingInfo&, RoutingInfo&) override { return kNotImplemented; }
    tresult activateBus(MediaType, BusDirection, int32, TBool) override { return kResultOk; }
    tresult setActive(TBool) override { return kResultOk; }
    // One byte is the whole preset. Smoothing is playback history and
    // must start afresh when an archived insert is loaded.
    tresult setState(IBStream* stream) override {
        if (!hasLevel()) return kNotImplemented;
        uint8 value = 0;
        int32 count = 0;
        if (!stream || stream->read(&value, 1, &count) != kResultOk || count != 1 || value > 100)
            return kInvalidArgument;
        level = value;
        return kResultOk;
    }
    tresult getState(IBStream* stream) override {
        if (!hasLevel()) return kNotImplemented;
        int32 count = 0;
        return stream && stream->write(&level, 1, &count) == kResultOk && count == 1
            ? kResultOk : kResultFalse;
    }
    tresult setBusArrangements(SpeakerArrangement* in, int32 n, SpeakerArrangement* out, int32 m) override {
        if (n != 1 || m != 1 || *in != *out) return kResultFalse;
        if (*in != SpeakerArr::kMono && *in != SpeakerArr::kStereo) return kResultFalse;
        channels = *in == SpeakerArr::kMono ? 1 : 2;
        return kResultOk;
    }
    tresult getBusArrangement(BusDirection, int32 index, SpeakerArrangement& layout) override {
        if (index != 0) return kInvalidArgument;
        layout = channels == 1 ? SpeakerArr::kMono : SpeakerArr::kStereo;
        return kResultOk;
    }
    tresult canProcessSampleSize(int32 size) override { return size == kSample32 ? kResultOk : kResultFalse; }
    uint32 getLatencySamples() override { return effect == Effect::latency ? length : 0; }
    uint32 getTailSamples() override { return effect == Effect::latency || hasLevel() ? 0 : length; }
    tresult setupProcessing(ProcessSetup&) override { return kResultOk; }
    tresult setProcessing(TBool) override { return kResultOk; }
    tresult process(ProcessData& block) override {
        if (block.numSamples == 0) return kResultOk;
        if (effect == Effect::interrupted && processed) return kInternalError;
        if (block.numInputs != 1 || block.numOutputs != 1 || block.symbolicSampleSize != kSample32 ||
            block.inputs[0].numChannels != channels || block.outputs[0].numChannels != channels)
            return kInvalidArgument;
        processed = true;
        block.outputs[0].silenceFlags = 0;
        if (hasLevel()) {
            // Smooth once per block, not per sample. Different host block
            // sizes then change the attack even with identical input PCM.
            const float gain = level / 100.0f;
            if (effect == Effect::amp) drive += (gain - drive) * 0.25f;
            for (int ch = 0; ch < channels; ++ch) {
                const auto* input = block.inputs[0].channelBuffers32[ch];
                auto* output = block.outputs[0].channelBuffers32[ch];
                for (int i = 0; i < block.numSamples; ++i)
                    output[i] = effect == Effect::gain ? input[i] * gain : 0.6f * std::tanh(input[i] * 10 * drive);
            }
            return kResultOk;
        }
        for (int frame = 0; frame < block.numSamples; ++frame) {
            for (int ch = 0; ch < channels; ++ch) {
                const float sample = block.inputs[0].channelBuffers32[ch][frame];
                block.outputs[0].channelBuffers32[ch][frame] = effect == Effect::latency ? history[ch][cursor]
                    : sample * 0.5f + history[ch][cursor] * 0.25f;
                history[ch][cursor] = sample;
            }
            cursor = (cursor + 1) % length;
        }
        return kResultOk;
    }
};

class Factory final : public IPluginFactory {
    std::atomic<uint32> references{1};
public:
    tresult queryInterface(const TUID iid, void** object) override {
        if (!object) return kInvalidArgument;
        *object = nullptr;
        if (memcmp(iid, FUnknown_iid, 16) && memcmp(iid, IPluginFactory_iid, 16)) return kNoInterface;
        *object = static_cast<IPluginFactory*>(this);
        addRef();
        return kResultOk;
    }
    uint32 addRef() override { return ++references; }
    uint32 release() override {
        const auto left = --references;
        if (!left) delete this;
        return left;
    }
    tresult getFactoryInfo(PFactoryInfo* info) override {
        *info = PFactoryInfo("AUdit Tests", "", "", 0);
        return kResultOk;
    }
    int32 countClasses() override { return static_cast<int32>(std::size(entries)); }
    tresult getClassInfo(int32 index, PClassInfo* info) override {
        if (index < 0 || index >= countClasses() || !info) return kInvalidArgument;
        const auto& entry = entries[index];
        *info = PClassInfo(entry.id, PClassInfo::kManyInstances, kVstAudioEffectClass, entry.name);
        return kResultOk;
    }
    tresult createInstance(FIDString cid, FIDString iid, void** object) override {
        if (!cid || !iid || !object) return kInvalidArgument;
        *object = nullptr;
        for (const auto& entry : entries) {
            if (memcmp(cid, entry.id, sizeof(TUID))) continue;
            auto* plugin = new Processor(entry.effect);
            const auto status = plugin->queryInterface(iid, object);
            plugin->release();
            return status;
        }
        return kInvalidArgument;
    }
};
}

extern "C" SMTG_EXPORT_SYMBOL IPluginFactory* PLUGIN_API GetPluginFactory() { return new Factory; }
