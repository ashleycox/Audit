#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN
/// Installs on a window whose content is the hosted vendor view. Capture is per request.
NS_SWIFT_UI_ACTOR
@interface AUPluginDisplayReader : NSObject
+ (void)installInWindow:(NSWindow *)window NS_SWIFT_NAME(install(in:));
// Use the same window eligibility check when validating the command and when handling it, so it is
// offered only for a registered vendor window.
+ (BOOL)canReadWindow:(nullable NSWindow *)window NS_SWIFT_NAME(canRead(_:));
+ (BOOL)isDisplaySheet:(nullable NSWindow *)sheet;
+ (BOOL)readWindow:(nullable NSWindow *)window NS_SWIFT_NAME(read(_:));
+ (NSAlert *)resultForLines:(NSArray<NSString *> *)lines error:(nullable NSString *)error NS_SWIFT_NAME(result(lines:error:));
/// Reads an offscreen AppKit vendor view when a composited window image is unavailable.
+ (void)recogniseTextInView:(NSView *)view completion:(void (^)(NSArray<NSString *> *, NSString * _Nullable))completion
    NS_SWIFT_NAME(recogniseText(in:completion:));
@end
NS_ASSUME_NONNULL_END
