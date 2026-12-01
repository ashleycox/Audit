#import <Foundation/Foundation.h>
#include "Renderer.hpp"
#include "OfflineStream.hpp"
#include "Editor.hpp"
#include "Live.hpp"
#include "AuthorizedBundle.hpp"

using namespace AuditHost;

static bool runCommand(int argc, const char* argv[], FILE* response) {
    require(argc >= 3, "Missing VST3 worker arguments.");
    NSString* command = @(argv[1]);
    // Some factories initialise native view classes during instantiation.
    [NSApplication sharedApplication];
    AuthorizedBundle bundle(argc, argv);
    Module module(bundle.path);
    // The catalogue command can inspect the factory without loading a selected class or its saved
    // parameter state.
    if ([command isEqualToString:@"scan"] && argc == 3) {
        NSData* json = [NSJSONSerialization dataWithJSONObject:module.scan() options:0 error:nil];
        require(json && fwrite(json.bytes, 1, json.length, response) == json.length, "Could not write the VST3 catalogue.");
        return false;
    }

    require(argc >= 5, "Missing plug-in class or state.");
    NSURL* file = [NSURL fileURLWithPath:@(argv[4])];
    Instance instance(module, @(argv[3]), file);
    if ([command isEqualToString:@"offline-stream"] && argc == 7) {
        streamOffline(instance, [@(argv[5]) doubleValue], [@(argv[6]) intValue], response);
        return true;
    }
    if ([command isEqualToString:@"live"] && argc == 6) {
        monitor(instance, file, [@(argv[5]) doubleValue], response);
    } else if (([command isEqualToString:@"render"] || [command isEqualToString:@"render-tail"]) && argc == 7) {
        const auto frames = render(instance, [NSURL fileURLWithPath:@(argv[5])], [NSURL fileURLWithPath:@(argv[6])],
                                   [command isEqualToString:@"render-tail"]);
        fprintf(response, "%lld\n", static_cast<long long>(frames));
    } else if (([command isEqualToString:@"editor"] || [command isEqualToString:@"parameters"]) && argc == 5) {
        edit(instance, [command isEqualToString:@"editor"], file);
    } else throw std::runtime_error("Unknown VST3 worker operation.");
    return false;
}

int main(int argc, const char* argv[]) {
    @autoreleasepool {
        // Reserve stdout for the protocol. Plug-ins may write diagnostics there.
        FILE* response = fdopen(dup(STDOUT_FILENO), "w");
        if (!response) return EXIT_FAILURE;
        dup2(STDERR_FILENO, STDOUT_FILENO);
        try {
            // Send the terminal acknowledgement after the processor, component and factory
            // have closed. A stalled vendor shutdown can still be cancelled by the parent.
            if (runCommand(argc, argv, response)) {
                const uint32_t finished = 0x41554F32;
                require(fwrite(&finished, sizeof(finished), 1, response) == 1, "Cannot finish the offline output.");
            }
            fclose(response);
            return EXIT_SUCCESS;
        } catch (const std::exception& error) {
            fprintf(response, "%s\n", error.what());
            fclose(response);
            return EXIT_FAILURE;
        }
    }
}
