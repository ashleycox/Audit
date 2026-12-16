#import "ConcurrentDocument.h"
#import <objc/message.h>

@implementation ConcurrentDocument
@dynamic documentEdited, hasUnautosavedChanges;

- (instancetype)init {
    return [super init];
}

+ (instancetype)reopenForURL:(NSURL *)url contents:(NSURL *)contentsURL type:(NSString *)typeName error:(NSError **)error {
    // Pass both URLs through to AppKit so recovery reads the autosaved contents and retains the
    // original document URL.
    return [[self alloc] initForURL:url withContentsOfURL:contentsURL ofType:typeName error:error];
}

- (void)scheduleAutosaving {
    // AppKit also calls this from its concurrent reopening initializer,
    // before a session or a window exists. Preserve the native scheduling
    // path on that queue without entering a main-actor Swift override.
    if (![NSThread isMainThread] || ![self scheduleProjectRecovery]) {
        [super scheduleAutosaving];
    }
}

- (BOOL)scheduleProjectRecovery {
    return NO;
}

- (void)declineCloseWithDelegate:(id)delegate selector:(SEL)selector contextInfo:(void *)contextInfo {
    [self replyToCloseWithDelegate:delegate selector:selector contextInfo:contextInfo allow:NO];
}

- (void)replyToCloseWithDelegate:(id)delegate selector:(SEL)selector contextInfo:(void *)contextInfo allow:(BOOL)allow {
    if (selector) {
        // NSDocument specifies this signature for the caller's shouldClose selector.
        ((void (*)(id, SEL, NSDocument *, BOOL, void *))objc_msgSend)(delegate, selector, self, allow, contextInfo);
    }
}
@end

@implementation ConcurrentDocumentController
- (NSDocument *)makeDocumentForURL:(NSURL *)url withContentsOfURL:(NSURL *)contentsURL
                            ofType:(NSString *)typeName error:(NSError **)error {
    return [super makeDocumentForURL:url withContentsOfURL:contentsURL ofType:typeName error:error];
}
@end
