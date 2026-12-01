#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN

/// Older AVAudioEngine connection methods raise an exception when a node rejects a format.
NS_INLINE BOOL AUditConnectLegacyAudioNodes(AVAudioEngine *engine, AVAudioNode *source,
                                            AVAudioNode *destination, AVAudioFormat *format,
                                            NSError * _Nullable * _Nullable error) {
    @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [engine connect:source to:destination format:format];
#pragma clang diagnostic pop
        return YES;
    } @catch (NSException *exception) {
        // Translate the Objective-C exception into a format error that Swift can handle.
        if (error) {
            NSString *reason = exception.reason ?: @"An audio node rejected the connection format.";
            *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:kAudioUnitErr_FormatNotSupported
                                      userInfo:@{NSLocalizedDescriptionKey: reason}];
        }
        return NO;
    }
}

NS_ASSUME_NONNULL_END
