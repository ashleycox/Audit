#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

NSArray<NSString *> *AUditAppKitVoiceIdentifiers(void);
NSDictionary<NSString *, NSString *> * _Nullable AUditAppKitVoiceDetails(NSString *identifier);

/// Some installed system voices are available only through AppKit's speech synthesizer.
NS_SWIFT_UI_ACTOR
@interface AppKitSpeechVoice : NSObject
- (nullable instancetype)initWithIdentifier:(NSString *)identifier
                                rateFactor:(float)rateFactor
                                     error:(NSError **)error;
// Write one passage at a time. Completion marks the end of the file write, after which the Swift
// caller may read or remove the URL.
- (void)writeText:(NSString *)text toURL:(NSURL *)url
    completionHandler:(void (^)(NSError * _Nullable error))completionHandler
    NS_SWIFT_NAME(write(_:to:completionHandler:));
- (void)cancel;
@end

NS_ASSUME_NONNULL_END
