#pragma once
#import <AVFoundation/AVFoundation.h>
#include <cmath>
#include "Module.hpp"
#include "pluginterfaces/vst/ivstprocesscontext.h"

namespace AuditHost {

// Some musical effects smooth parameter changes over a whole process block.
constexpr int renderBlockSize = 256;

class Processing {
    Instance& plugin;
    bool active = false, processing = false;
public:
    int32 sampleSize;
    std::vector<AudioBusBuffers> inputs, outputs;
    explicit Processing(Instance& plugin) : plugin(plugin) {}

    void start(double rate, int channels, int block, ProcessModes mode = kOffline) {
        require(channels >= 1 && channels <= 64, "Unsupported channel count for this VST3 effect.");
        auto inspect = [&](BusDirection direction) {
            const int32 count = plugin.component->getBusCount(kAudio, direction);
            require(count >= 1 && count <= 128, "The VST3 effect has no usable main audio bus.");
            std::vector<SpeakerArrangement> arrangements(count);
            for (int32 i = 0; i < count; ++i) {
                BusInfo info{};
                require(plugin.component->getBusInfo(kAudio, direction, i, info) == kResultOk &&
                        (i != 0 || info.busType == kMain), "Unsupported VST3 main bus arrangement.");
                require(plugin.processor->getBusArrangement(direction, i, arrangements[i]) == kResultOk, "Cannot inspect VST3 channel layout.");
            }
            // Negotiate standard mono and stereo arrangements directly. For wider layouts require
            // the plug-in to accept the requested channel count.
            if (channels == 1) arrangements[0] = SpeakerArr::kMono;
            else if (channels == 2) arrangements[0] = SpeakerArr::kStereo;
            else require(SpeakerArr::getChannelCount(arrangements[0]) == channels, "The plug-in cannot preserve the requested multichannel arrangement.");
            return arrangements;
        };
        auto ins = inspect(kInput), outs = inspect(kOutput);
        plugin.processor->setBusArrangements(ins.data(), static_cast<int32>(ins.size()), outs.data(), static_cast<int32>(outs.size()));
        auto prepare = [&](BusDirection direction, const std::vector<SpeakerArrangement>& wanted, std::vector<AudioBusBuffers>& buffers) {
            buffers.resize(wanted.size());
            for (size_t i = 0; i < wanted.size(); ++i) {
                SpeakerArrangement actual{};
                require(plugin.processor->getBusArrangement(direction, static_cast<int32>(i), actual) == kResultOk, "Cannot read the VST3 bus format.");
                if (!i) {
                    require(actual == wanted[i], "The VST3 effect rejected the source channel layout.");
                    require(plugin.component->activateBus(kAudio, direction, 0, true) == kResultOk, "Cannot activate the VST3 main audio bus.");
                    buffers[i].numChannels = channels;
                } else { plugin.component->activateBus(kAudio, direction, static_cast<int32>(i), false); }
            }
        };
        prepare(kInput, ins, inputs); prepare(kOutput, outs, outputs);
        sampleSize = plugin.processor->canProcessSampleSize(kSample32) == kResultOk ? kSample32 : kSample64;
        require(plugin.processor->canProcessSampleSize(sampleSize) == kResultOk, "Unsupported VST3 sample representation.");
        ProcessSetup setup{mode, sampleSize, block, rate};
        require(plugin.processor->setupProcessing(setup) == kResultOk, "The VST3 effect rejected the requested processing mode.");
        require(plugin.component->setActive(true) == kResultOk, "The VST3 effect could not activate.");
        active = true;
        const auto status = plugin.processor->setProcessing(true);
        require(status == kResultOk || status == kNotImplemented, "The VST3 processor could not start.");
        processing = true;
    }

    ~Processing() {
        if (processing) plugin.processor->setProcessing(false);
        if (active) plugin.component->setActive(false);
    }
};

inline int64_t render(Instance& plugin, NSURL* source, NSURL* destination, bool includeTail) {
    NSError* error = nil;
    AVAudioFile* input = [[AVAudioFile alloc] initForReading:source commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:&error];
    require(input != nil, "Unable to decode the VST3 input.");
    const int channels = int(input.processingFormat.channelCount);
    const double rate = input.processingFormat.sampleRate;
    constexpr int block = renderBlockSize;
    Processing engine(plugin);
    engine.start(rate, channels, block);
    AVAudioPCMBuffer* from = [[AVAudioPCMBuffer alloc] initWithPCMFormat:input.processingFormat frameCapacity:block];
    AVAudioPCMBuffer* to = [[AVAudioPCMBuffer alloc] initWithPCMFormat:input.processingFormat frameCapacity:block];
    NSMutableDictionary* fileSettings = [input.processingFormat.settings mutableCopy];
    fileSettings[AVLinearPCMIsNonInterleaved] = @NO;
    AVAudioFile* output = [[AVAudioFile alloc] initForWriting:destination settings:fileSettings
                                                commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:&error];
    require(output && from && to, "Unable to create the VST3 output.");
    std::vector<float*> inputPointers(channels), outputPointers(channels);
    std::vector<double*> input64(channels), output64(channels);
    std::vector<double> doubleInput, doubleOutput;
    if (engine.sampleSize == kSample64) {
        doubleInput.resize(channels * block); doubleOutput.resize(channels * block);
    }
    for (int i = 0; i < channels; ++i) {
        inputPointers[i] = from.floatChannelData[i]; outputPointers[i] = to.floatChannelData[i];
        if (engine.sampleSize == kSample64) {
            input64[i] = doubleInput.data() + i * block; output64[i] = doubleOutput.data() + i * block;
        }
    }
    if (engine.sampleSize == kSample32) {
        engine.inputs[0].channelBuffers32 = inputPointers.data(); engine.outputs[0].channelBuffers32 = outputPointers.data();
    } else {
        engine.inputs[0].channelBuffers64 = input64.data(); engine.outputs[0].channelBuffers64 = output64.data();
    }
    ProcessData process;
    process.processMode = kOffline; process.symbolicSampleSize = engine.sampleSize;
    process.numInputs = static_cast<int32>(engine.inputs.size()); process.inputs = engine.inputs.data();
    process.numOutputs = static_cast<int32>(engine.outputs.size()); process.outputs = engine.outputs.data();
    ProcessContext timing{};
    timing.state = ProcessContext::kPlaying;
    timing.sampleRate = rate;
    process.processContext = &timing;
    auto changes = IPtr<Changes>::adopt(new Changes(plugin.parameters()));
    process.inputParameterChanges = changes.get();
    auto outgoing = IPtr<Changes>::adopt(new Changes());
    process.outputParameterChanges = outgoing.get();
    int64_t discarded = plugin.processor->getLatencySamples();
    const auto reportedTail = includeTail ? plugin.processor->getTailSamples() : 0u;
    const bool measureTail = includeTail && reportedTail == 0;
    const int64_t tail = measureTail || reportedTail == kInfiniteTail ? static_cast<int64_t>(std::ceil(30.0 * rate)) : reportedTail;
    int64_t audibleEnd = input.length;
    const int64_t silenceWindow = static_cast<int64_t>(std::ceil(rate));
    require(input.length >= 0 && input.length <= INT64_MAX - tail - discarded, "The VST3 output is too long.");
    const int64_t length = input.length + tail;
    int64_t written = 0;
    while (written < length) {
        @autoreleasepool {
            const int frames = static_cast<int>(std::min<int64_t>(block, length - written + discarded));
            const int requested = static_cast<int>(std::min<int64_t>(frames, input.length - input.framePosition));
            if (requested) require([input readIntoBuffer:from frameCount:requested error:&error] && from.frameLength == requested,
                                   "The VST3 input ended unexpectedly.");
            for (int ch = 0; ch < channels; ++ch) {
                std::fill(inputPointers[ch] + requested, inputPointers[ch] + frames, 0.f);
                std::fill_n(outputPointers[ch], frames, 0.f);
                if (engine.sampleSize == kSample64) {
                    std::copy_n(inputPointers[ch], frames, input64[ch]);
                    std::fill_n(output64[ch], frames, 0.0);
                }
            }
            engine.inputs[0].silenceFlags = requested ? 0 : UINT64_MAX;
            engine.outputs[0].silenceFlags = 0;
            outgoing->clear();
            process.numSamples = frames;
            require(plugin.processor->process(process) == kResultOk, "The VST3 effect failed during rendering.");
            process.inputParameterChanges = nullptr;
            timing.projectTimeSamples += frames;
            const int skip = static_cast<int>(std::min<int64_t>(discarded, frames));
            discarded -= skip;
            if (skip < frames) {
                for (int ch = 0; ch < channels; ++ch) {
                    if (engine.outputs[0].silenceFlags & (uint64_t{1} << ch))
                        std::fill_n(outputPointers[ch], frames - skip, 0.f);
                    else if (engine.sampleSize == kSample64)
                        std::copy_n(output64[ch] + skip, frames - skip, outputPointers[ch]);
                    else if (skip) memmove(outputPointers[ch], outputPointers[ch] + skip, size_t(frames - skip) * sizeof(float));
                }
                if (measureTail && written + frames - skip > input.length) {
                    const int first = static_cast<int>(std::max<int64_t>(0, input.length - written));
                    for (int index = frames - skip - 1; index >= first; --index) {
                        bool audible = false;
                        for (int ch = 0; ch < channels; ++ch) audible |= std::abs(outputPointers[ch][index]) > 0.000001f;
                        if (audible) { audibleEnd = written + index + 1; break; }
                    }
                }
                to.frameLength = frames - skip;
                require([output writeFromBuffer:to error:&error], "Unable to write the VST3 output.");
                written += frames - skip;
                if (measureTail && written - audibleEnd >= silenceWindow) break;
            }
        }
    }
    return measureTail ? audibleEnd : written;
}
}
