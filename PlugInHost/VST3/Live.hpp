#pragma once
#include "Renderer.hpp"
#include "Editor.hpp"
#include <array>
#include <thread>

namespace AuditHost {
// Framing is local native-endian UInt32 followed by interleaved stereo Float32.
// One non-real-time transport thread owns stdin/stdout. AppKit owns editor windows.
inline bool readPacket(void* target, size_t bytes) {
    auto* destination = static_cast<unsigned char*>(target);
    size_t offset = 0;
    while (offset < bytes) {
        const auto count = fread(destination + offset, 1, bytes - offset, stdin);
        if (!count) {
            // A disconnect between packets is a normal stop. EOF after a partial packet means the
            // two sides lost framing.
            require(feof(stdin) && offset == 0, "The live input ended within an audio packet.");
            return false;
        }
        offset += count;
    }
    return true;
}

inline void monitor(Instance& plugin, NSURL* settings, double rate, FILE* response) {
    constexpr uint32_t maximum = renderBlockSize;
    require(std::isfinite(rate) && rate >= 1000 && rate <= 768000, "Unsupported live sample rate.");
    Processing engine(plugin);
    engine.start(rate, 2, maximum, kRealtime);
    std::array<float, maximum * 2> interleaved{};
    std::array<std::array<float, maximum>, 2> input{}, output{};
    std::array<std::array<double, maximum>, 2> preciseInput{}, preciseOutput{};
    float* ins[]{input[0].data(), input[1].data()};
    float* outs[]{output[0].data(), output[1].data()};
    double* ins64[]{preciseInput[0].data(), preciseInput[1].data()};
    double* outs64[]{preciseOutput[0].data(), preciseOutput[1].data()};
    if (engine.sampleSize == kSample32) {
        engine.inputs[0].channelBuffers32 = ins;
        engine.outputs[0].channelBuffers32 = outs;
    } else {
        engine.inputs[0].channelBuffers64 = ins64;
        engine.outputs[0].channelBuffers64 = outs64;
    }
    ProcessData block{};
    block.processMode = kRealtime;
    block.symbolicSampleSize = engine.sampleSize;
    block.numInputs = static_cast<int32>(engine.inputs.size());
    block.inputs = engine.inputs.data();
    block.numOutputs = static_cast<int32>(engine.outputs.size());
    block.outputs = engine.outputs.data();
    ProcessContext clock{};
    clock.state = ProcessContext::kPlaying;
    clock.sampleRate = rate;
    block.processContext = &clock;
    auto outgoing = IPtr<Changes>::adopt(new Changes());
    block.outputParameterChanges = outgoing.get();
    auto initial = plugin.parameters();
    const uint32_t hello[]{0x41554C31, maximum, plugin.processor->getLatencySamples()};
    require(fwrite(hello, sizeof(uint32_t), 3, response) == 3 && !fflush(response), "Cannot open the live output.");
    std::atomic<bool> done{false};
    bool editorOpen = false, mainFinished = false;
    bool* open = &editorOpen;
    bool* finished = &mainFinished;
    std::exception_ptr error;
    auto io = std::thread([&] {
        @autoreleasepool {
            try {
                uint64_t revision = UINT64_MAX;
                uint32_t frames;
                while (readPacket(&frames, sizeof(frames)) && frames) {
                    // | frames == UINT32_MAX - 1)|These reserved frame counts are editor requests,
                    // with separate values for the vendor and generic interfaces.
                    if (frames == UINT32_MAX || frames == UINT32_MAX - 1) {
                        const bool vendor = frames == UINT32_MAX;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (!*open && !done.load()) {
                                *open = true;
                                try {
                                    edit(plugin, vendor, settings, false);
                                } catch (const std::exception& e) {
                                    NSAlert* alert = [[NSAlert alloc] init];
                                    alert.messageText = @(e.what());
                                    [alert runModal];
                                }
                                *open = false;
                            }
                        });
                        continue;
                    }
                    require(frames <= maximum, "Invalid live audio packet size.");
                    require(readPacket(interleaved.data(), size_t(frames) * 2 * sizeof(float)), "Missing live audio packet.");
                    for (uint32_t i = 0; i < frames; ++i) for (int ch = 0; ch < 2; ++ch) {
                        if (engine.sampleSize == kSample32) { input[ch][i] = interleaved[2*i + ch]; output[ch][i] = 0; }
                        else { preciseInput[ch][i] = interleaved[2*i + ch]; preciseOutput[ch][i] = 0; }
                    }
                    auto current = plugin.handler->revision.load(std::memory_order_acquire);
                    IPtr<Changes> changes;
                    if (current != revision) {
                        if (revision == UINT64_MAX) {
                            for (const auto& pair : plugin.handler->snapshot()) initial[pair.first] = pair.second;
                            changes = IPtr<Changes>::adopt(new Changes(initial));
                        } else changes = IPtr<Changes>::adopt(new Changes(plugin.handler->snapshot()));
                        revision = current;
                    }
                    block.inputParameterChanges = changes.get();
                    block.numSamples = frames;
                    engine.inputs[0].silenceFlags = engine.outputs[0].silenceFlags = 0;
                    outgoing->clear();
                    require(plugin.processor->process(block) == kResultOk, "The live VST3 processor stopped.");
                    clock.projectTimeSamples += frames;
                    for (uint32_t i = 0; i < frames; ++i) for (int ch = 0; ch < 2; ++ch)
                        interleaved[2*i + ch] = (engine.outputs[0].silenceFlags & (1u << ch)) ? 0.f :
                            (engine.sampleSize == kSample32 ? output[ch][i] : float(preciseOutput[ch][i]));
                    require(fwrite(interleaved.data(), sizeof(float), frames * 2, response) == frames * 2 && !fflush(response),
                            "The live monitor output disconnected.");
                }
            } catch (...) { error = std::current_exception(); }
            done.store(true, std::memory_order_release);
            dispatch_async(dispatch_get_main_queue(), ^{ *finished = true; if (NSApp.modalWindow) [NSApp abortModal]; });
        }
    });
    while (!mainFinished || editorOpen) {
        @autoreleasepool {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, false);
        }
    }
    // Finish the transport thread before saving plug-in state or releasing the processing buffers
    // it references.
    io.join();
    if (error) std::rethrow_exception(error);
    plugin.save(settings);
}
}
