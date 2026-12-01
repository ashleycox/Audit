#pragma once
#include "Renderer.hpp"

namespace AuditHost {

// Native-endian packets are private to the parent and its bundled helper. The parent
// batches socket traffic; the plug-in sees the same 256-frame process calls as file rendering.
inline void streamOffline(Instance& plugin, double rate, int channels, FILE* response) {
    constexpr uint32_t maximum = 4096;
    constexpr uint32_t blockSize = renderBlockSize;
    require(std::isfinite(rate) && rate > 0 && rate <= UINT32_MAX, "Invalid offline sample rate.");
    Processing engine(plugin);
    engine.start(rate, channels, blockSize);
    const uint32_t greeting[]{0x41554F31, maximum, plugin.processor->getLatencySamples(), plugin.processor->getTailSamples()};
    require(fwrite(greeting, sizeof(uint32_t), 4, response) == 4 && !fflush(response), "Cannot open the offline output.");

    std::vector<float> incoming(maximum * channels), outgoing(maximum * channels);
    std::vector<float> in32(blockSize * channels), out32(blockSize * channels);
    std::vector<double> in64, out64;
    std::vector<float*> ins32(channels), outs32(channels);
    std::vector<double*> ins64(channels), outs64(channels);
    if (engine.sampleSize == kSample64) {
        in64.resize(blockSize * channels);
        out64.resize(blockSize * channels);
    }
    for (int ch = 0; ch < channels; ++ch) {
        ins32[ch] = in32.data() + ch * blockSize;
        outs32[ch] = out32.data() + ch * blockSize;
        if (engine.sampleSize == kSample64) {
            ins64[ch] = in64.data() + ch * blockSize;
            outs64[ch] = out64.data() + ch * blockSize;
        }
    }
    if (engine.sampleSize == kSample64) {
        engine.inputs[0].channelBuffers64 = ins64.data();
        engine.outputs[0].channelBuffers64 = outs64.data();
    } else {
        engine.inputs[0].channelBuffers32 = ins32.data();
        engine.outputs[0].channelBuffers32 = outs32.data();
    }
    ProcessContext timing{};
    timing.state = ProcessContext::kPlaying;
    timing.sampleRate = rate;
    ProcessData data{};
    data.processMode = kOffline;
    data.symbolicSampleSize = engine.sampleSize;
    data.numInputs = static_cast<int32>(engine.inputs.size());
    data.numOutputs = static_cast<int32>(engine.outputs.size());
    data.inputs = engine.inputs.data();
    data.outputs = engine.outputs.data();
    data.processContext = &timing;
    auto initial = IPtr<Changes>::adopt(new Changes(plugin.parameters()));
    auto changes = IPtr<Changes>::adopt(new Changes());
    data.inputParameterChanges = initial.get();
    data.outputParameterChanges = changes.get();
    for (;;) {
        @autoreleasepool {
            uint32_t header[2]{};
            require(fread(header, sizeof(uint32_t), 2, stdin) == 2, "The offline input disconnected.");
            const auto frames = header[0], supplied = header[1];
            require(frames <= maximum && supplied <= frames, "Invalid offline packet.");
            if (!frames) break;
            const auto payload = static_cast<size_t>(supplied) * channels;
            require(fread(incoming.data(), sizeof(float), payload, stdin) == payload, "Incomplete offline input.");
            for (uint32_t offset = 0; offset < frames; offset += blockSize) {
                const auto count = std::min(blockSize, frames - offset);
                // A packet may request more output frames than it supplies as input. Pass silence
                // for the remainder so the same processor can drain its tail.
                const auto actual = offset < supplied ? std::min(count, supplied - offset) : 0;
                for (int ch = 0; ch < channels; ++ch) {
                    if (actual) std::copy_n(incoming.data() + ch * supplied + offset, actual, ins32[ch]);
                    std::fill(ins32[ch] + actual, ins32[ch] + count, 0.f);
                    if (engine.sampleSize == kSample64) {
                        std::copy_n(ins32[ch], count, ins64[ch]);
                        std::fill_n(outs64[ch], count, 0.0);
                    } else std::fill_n(outs32[ch], count, 0.f);
                }
                engine.inputs[0].silenceFlags = actual ? 0 : UINT64_MAX;
                engine.outputs[0].silenceFlags = 0;
                data.numSamples = static_cast<int32>(count);
                changes->clear();
                require(plugin.processor->process(data) == kResultOk, "The VST3 effect failed during processing.");
                data.inputParameterChanges = nullptr;
                timing.projectTimeSamples += count;
                for (int ch = 0; ch < channels; ++ch) {
                    float* target = outgoing.data() + ch * frames + offset;
                    if (engine.outputs[0].silenceFlags & (uint64_t{1} << ch)) std::fill_n(target, count, 0.f);
                    else if (engine.sampleSize == kSample64) std::copy_n(outs64[ch], count, target);
                    else std::copy_n(outs32[ch], count, target);
                }
            }
            const auto result = static_cast<size_t>(frames) * channels;
            const uint32_t accepted[]{0x41554F33, frames};
            require(fwrite(accepted, sizeof(uint32_t), 2, response) == 2, "Cannot frame the offline output.");
            require(fwrite(outgoing.data(), sizeof(float), result, response) == result && !fflush(response),
                    "The offline output disconnected.");
        }
    }
}
}
