#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// AppKit calls -init on its opening queue when a document opts into concurrent reading.
/// Only the immutable snapshot holder is created at that point. Views stay on the main actor.
@interface ConcurrentDocument : NSDocument
// Expose the initializer and document reopening to Swift's concurrent read path. Window creation
// still belongs to the UI side of the document lifecycle.
- (instancetype)init NS_DESIGNATED_INITIALIZER NS_SWIFT_NONISOLATED;
/// Use AppKit's reopening initializer on a worker for document types that support concurrent reads.
+ (nullable instancetype)reopenForURL:(nullable NSURL *)url contents:(NSURL *)contentsURL
                                 type:(NSString *)typeName error:(NSError **)error
    NS_SWIFT_NONISOLATED NS_SWIFT_NAME(reopen(original:contents:type:));
/// Reopening an autosave asks this from the same background opening queue.
@property (readonly, getter=isDocumentEdited) BOOL documentEdited NS_SWIFT_NONISOLATED;
@property (readonly) BOOL hasUnautosavedChanges NS_SWIFT_NONISOLATED;
/// Called on the main thread only. Return YES when the open project
/// has taken responsibility for scheduling periodic recovery.
- (BOOL)scheduleProjectRecovery;
- (void)declineCloseWithDelegate:(id)delegate selector:(nullable SEL)selector contextInfo:(nullable void *)contextInfo;
- (void)replyToCloseWithDelegate:(id)delegate selector:(nullable SEL)selector contextInfo:(nullable void *)contextInfo allow:(BOOL)allow NS_SWIFT_NAME(replyToClose(withDelegate:selector:contextInfo:allow:));
@end

/// AppKit invokes this factory on its opening queue for concurrently readable documents.
@interface ConcurrentDocumentController : NSDocumentController
- (nullable NSDocument *)makeDocumentForURL:(nullable NSURL *)url withContentsOfURL:(NSURL *)contentsURL
                                     ofType:(NSString *)typeName error:(NSError **)error NS_SWIFT_NONISOLATED;
@end

NS_ASSUME_NONNULL_END
