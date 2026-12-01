#pragma once
#include "Module.hpp"

namespace AuditHost {
class AuthorizedBundle {
    NSURL* scoped = nil;
    bool active = false;
public:
    NSString* path;

    AuthorizedBundle(int& argc, const char* argv[]) : path(@(argv[2])) {
        // | strcmp(argv[argc-2], "--bundle-bookmark"))|The parent app can append a bookmark to the
        // command. Leave the original argument count intact when that trailer is absent.
        if (argc < 5 || strcmp(argv[argc-2], "--bundle-bookmark")) return;
        NSURL* file = [NSURL fileURLWithPath:@(argv[argc-1])];
        NSData* bookmark = [NSData dataWithContentsOfURL:file];
        require(bookmark != nil, "The VST3 folder authorization could not be read.");
        BOOL stale = NO;
        scoped = [NSURL URLByResolvingBookmarkData:bookmark
            options:(NSURLBookmarkResolutionWithoutUI | NSURLBookmarkResolutionWithoutMounting | NSURLBookmarkResolutionWithoutImplicitStartAccessing)
            relativeToURL:nil bookmarkDataIsStale:&stale error:nil];
        require(scoped.isFileURL && [scoped.pathExtension caseInsensitiveCompare:@"vst3"] == NSOrderedSame,
                "Choose the VST3 folder again to renew access.");
        NSString* expected = [NSURL fileURLWithPath:path].URLByStandardizingPath.path;
        // Verify the resolved bookmark names the bundle requested by the parent before using its
        // scoped access.
        require([scoped.URLByStandardizingPath.path isEqualToString:expected], "The VST3 bundle moved while opening it.");
        active = [scoped startAccessingSecurityScopedResource];
        path = scoped.path;
        argc -= 2;
    }
    ~AuthorizedBundle() { if (active) [scoped stopAccessingSecurityScopedResource]; }
};
}
