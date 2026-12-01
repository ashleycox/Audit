#pragma once
#include "HostInterfaces.hpp"

namespace AuditHost {
inline NSString* text(const TChar* string, size_t capacity = 128) {
    size_t count = 0;
    // Vendor fixed-size text buffers can use the entire field. Bound the read even if a null
    // terminator is absent.
    while (count < capacity && string[count]) ++count;
    return [NSString stringWithCharacters:reinterpret_cast<const unichar*>(string) length:count];
}

inline NSString* uid(const TUID id) {
    constexpr char hex[] = "0123456789ABCDEF";
    char result[33] = {};
    for (size_t i = 0; i < 16; ++i) {
        auto b = static_cast<unsigned char>(id[i]);
        result[i * 2] = hex[b >> 4]; result[i * 2 + 1] = hex[b & 15];
    }
    return @(result);
}

inline NSString* boundedName(const char* name, size_t capacity) {
    return [[NSString alloc] initWithBytes:name length:strnlen(name, capacity) encoding:NSUTF8StringEncoding] ?: @"Unknown";
}

class Module {
    CFBundleRef bundle;
    bool (*exitBundle)() = nullptr;
public:
    IPtr<IPluginFactory> factory;
    IPtr<Context> context = IPtr<Context>::adopt(new Context);

    explicit Module(NSString* path) {
        NSURL* url = [NSURL fileURLWithPath:path isDirectory:YES];
        bundle = CFBundleCreate(kCFAllocatorDefault, (__bridge CFURLRef)url);
        require(bundle && CFBundleLoadExecutableAndReturnError(bundle, nullptr), "The VST3 bundle could not be loaded on this Mac.");
        auto entry = reinterpret_cast<bool(*)(CFBundleRef)>(CFBundleGetFunctionPointerForName(bundle, CFSTR("bundleEntry")));
        auto getFactory = reinterpret_cast<IPluginFactory*(*)()>(CFBundleGetFunctionPointerForName(bundle, CFSTR("GetPluginFactory")));
        // | entry(bundle))|Some bundles expose a macOS entry point. Run it before retrieving the
        // factory when the symbol is present.
        require(getFactory && (!entry || entry(bundle)), "The VST3 bundle could not initialise.");
        exitBundle = reinterpret_cast<bool(*)()>(CFBundleGetFunctionPointerForName(bundle, CFSTR("bundleExit")));
        factory = IPtr<IPluginFactory>::adopt(getFactory());
        require(factory.get(), "The VST3 factory is unavailable.");
        if (auto extended = query<IPluginFactory3>(factory.get(), IPluginFactory3_iid)) extended->setHostContext(context.get());
    }
    ~Module() {
        factory.reset();
        if (exitBundle) exitBundle();
        if (bundle) CFRelease(bundle);
    }

    NSArray* scan() const {
        PFactoryInfo vendor{};
        factory->getFactoryInfo(&vendor);
        NSMutableArray* entries = [NSMutableArray array];
        for (int32 i = 0; i < factory->countClasses(); ++i) {
            PClassInfo info{};
            if (factory->getClassInfo(i, &info) != kResultOk || strcmp(info.category, kVstAudioEffectClass)) continue;
            [entries addObject:@{@"id": uid(info.cid), @"name": boundedName(info.name, sizeof(info.name)),
                                 @"vendor": boundedName(vendor.vendor, sizeof(vendor.vendor))}];
        }
        return entries;
    }
    void classID(NSString* desired, TUID& result) const {
        for (int32 i = 0; i < factory->countClasses(); ++i) {
            PClassInfo info{};
            if (factory->getClassInfo(i, &info) == kResultOk && !strcmp(info.category, kVstAudioEffectClass) &&
                [desired caseInsensitiveCompare:uid(info.cid)] == NSOrderedSame) {
                memcpy(result, info.cid, sizeof(TUID)); return;
            }
        }
        throw std::runtime_error("The saved VST3 class is missing from this bundle.");
    }
};

class Instance {
    bool independent = false;
    IPtr<IConnectionPoint> componentConnection, controllerConnection;
public:
    IPtr<IComponent> component;
    IPtr<IAudioProcessor> processor;
    IPtr<IEditController> controller;
    IPtr<EditHandler> handler = IPtr<EditHandler>::adopt(new EditHandler);
    NSMutableDictionary* settings;

    Instance(Module& module, NSString* className, NSURL* file) {
        NSData* json = [NSData dataWithContentsOfURL:file];
        require(json != nil, "Unable to read the VST3 insert state.");
        id decoded = [NSJSONSerialization JSONObjectWithData:json options:NSJSONReadingMutableContainers error:nil];
        require([decoded isKindOfClass:NSMutableDictionary.class], "The VST3 insert state is invalid.");
        settings = decoded;
        TUID cls;
        module.classID(className, cls);
        IComponent* instance = nullptr;
        require(module.factory->createInstance(cls, IComponent_iid, reinterpret_cast<void**>(&instance)) == kResultOk && instance,
                "Unable to create the VST3 component.");
        component = IPtr<IComponent>::adopt(instance);
        require(component->initialize(module.context.get()) == kResultOk, "VST3 component initialisation failed.");
        processor = query<IAudioProcessor>(component.get(), IAudioProcessor_iid);
        require(processor.get(), "This VST3 class has no audio processor.");
        controller = query<IEditController>(component.get(), IEditController_iid);
        if (!controller && component->getControllerClassId(cls) == kResultOk) {
            IEditController* edit = nullptr;
            if (module.factory->createInstance(cls, IEditController_iid, reinterpret_cast<void**>(&edit)) == kResultOk && edit) {
                controller = IPtr<IEditController>::adopt(edit);
                require(controller->initialize(module.context.get()) == kResultOk, "The VST3 edit controller failed to initialise.");
                independent = true;
            }
        }
        if (controller) {
            controller->setComponentHandler(handler.get());
            if (independent) {
                componentConnection = query<IConnectionPoint>(component.get(), IConnectionPoint_iid);
                controllerConnection = query<IConnectionPoint>(controller.get(), IConnectionPoint_iid);
                if (componentConnection && controllerConnection) {
                    componentConnection->connect(controllerConnection.get());
                    controllerConnection->connect(componentConnection.get());
                }
            }
        }
        restore();
    }

    ~Instance() {
        if (componentConnection && controllerConnection) {
            componentConnection->disconnect(controllerConnection.get());
            controllerConnection->disconnect(componentConnection.get());
        }
        componentConnection.reset(); controllerConnection.reset();
        if (controller) {
            controller->setComponentHandler(nullptr);
            if (independent) controller->terminate();
        }
        component->terminate();
    }

    std::map<ParamID, ParamValue> parameters() const {
        std::map<ParamID, ParamValue> values;
        NSDictionary* saved = settings[@"parameters"];
        if ([saved isKindOfClass:NSDictionary.class]) {
            for (NSString* key in saved) {
                NSNumber* value = saved[key];
                NSScanner* scanner = [NSScanner scannerWithString:key];
                long long n = 0;
                if ([scanner scanLongLong:&n] && scanner.isAtEnd && n >= 0 && n <= UINT32_MAX &&
                    [value isKindOfClass:NSNumber.class] && std::isfinite(value.doubleValue))
                    values[static_cast<ParamID>(n)] = std::clamp(value.doubleValue, 0.0, 1.0);
            }
        }
        for (const auto& [id, v] : handler->snapshot()) values[id] = v;
        return values;
    }

    void save(NSURL* file) {
        NSMutableDictionary* state = [NSMutableDictionary dictionary];
        auto dsp = IPtr<MemoryStream>::adopt(new MemoryStream());
        if (component->getState(dsp.get()) == kResultOk && dsp->bytes.length) state[@"component"] = dsp->bytes;
        if (controller) {
            auto edit = IPtr<MemoryStream>::adopt(new MemoryStream());
            if (controller->getState(edit.get()) == kResultOk && edit->bytes.length) state[@"controller"] = edit->bytes;
        }
        if (state.count) {
            NSData* data = [NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
            require(data != nil, "Unable to encode the VST3 processor state.");
            settings[@"state"] = [data base64EncodedStringWithOptions:0];
        }
        NSMutableDictionary* values = [NSMutableDictionary dictionary];
        for (const auto& [id, value] : parameters()) values[[@(id) stringValue]] = @(value);
        settings[@"parameters"] = values;
        NSData* json = [NSJSONSerialization dataWithJSONObject:settings options:0 error:nil];
        require(json && [json writeToURL:file options:NSDataWritingAtomic error:nil], "Unable to save the VST3 insert state.");
    }
private:
    void restore() {
        NSString* encoded = settings[@"state"];
        if (encoded && ![encoded isEqual:NSNull.null]) {
            NSData* raw = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
            require(raw != nil, "Invalid VST3 state data.");
            NSDictionary* states = [NSPropertyListSerialization propertyListWithData:raw options:NSPropertyListImmutable format:nil error:nil];
            require([states isKindOfClass:NSDictionary.class], "Unrecognised VST3 state format.");
            if (NSData* data = states[@"component"]) {
                auto stream = IPtr<MemoryStream>::adopt(new MemoryStream(data));
                require(component->setState(stream.get()) == kResultOk, "The plug-in rejected its saved processor state.");
                stream->seek(0, IBStream::kIBSeekSet, nullptr);
                if (controller) controller->setComponentState(stream.get());
            }
            if (NSData* data = states[@"controller"]; data && controller) {
                auto stream = IPtr<MemoryStream>::adopt(new MemoryStream(data));
                controller->setState(stream.get());
            }
        } else if (controller) {
            auto stream = IPtr<MemoryStream>::adopt(new MemoryStream());
            if (component->getState(stream.get()) == kResultOk) {
                stream->seek(0, IBStream::kIBSeekSet, nullptr);
                controller->setComponentState(stream.get());
            }
        }
        if (controller) {
            for (const auto& [param, value] : parameters()) controller->setParamNormalized(param, value);
        }
    }
};
}
