#import "AppKitSpeechVoice.h"
#import <AppKit/AppKit.h>

// AVFAudio omits some voices that AppKit can still render to a file.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#pragma clang diagnostic ignored "-Wdeprecated-implementations"

NSArray<NSString *> *AUditAppKitVoiceIdentifiers(void) {
    return NSSpeechSynthesizer.availableVoices;
}

NSDictionary<NSString *, NSString *> *AUditAppKitVoiceDetails(NSString *identifier) {
    NSDictionary *attributes = [NSSpeechSynthesizer attributesForVoice:identifier];
    NSString *name = attributes[NSVoiceName];
    if (!name.length || ![identifier isEqualToString:attributes[NSVoiceIdentifier]]) return nil;
    return @{@"name": name, @"language": attributes[NSVoiceLocaleIdentifier] ?: @""};
}

static NSError *SpeechError(NSString *message) {
    return [NSError errorWithDomain:@"AUdit.Speech" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

@interface AppKitSpeechVoice () <NSSpeechSynthesizerDelegate>
@property(nonatomic, strong) NSSpeechSynthesizer *synthesizer;
@property(nonatomic, copy) void (^completion)(NSError *);
@property(nonatomic, strong) NSError *renderError;
@property(nonatomic) BOOL cancelled;
@end

@implementation AppKitSpeechVoice

- (instancetype)initWithIdentifier:(NSString *)identifier rateFactor:(float)rateFactor error:(NSError **)error {
    self = [super init];
    if (self) {
        // AppKit silently uses another voice for an unknown identifier.
        if ([NSSpeechSynthesizer.availableVoices containsObject:identifier]) {
            _synthesizer = [[NSSpeechSynthesizer alloc] initWithVoice:identifier];
        }
        if (!_synthesizer) {
            if (error) *error = SpeechError(@"The selected voice is unavailable.");
            return nil;
        }
        _synthesizer.delegate = self;
        _synthesizer.usesFeedbackWindow = NO;
        _synthesizer.rate *= rateFactor;
    }
    return self;
}

- (void)writeText:(NSString *)text toURL:(NSURL *)url completionHandler:(void (^)(NSError *))completionHandler {
    if (self.cancelled) {
        completionHandler([NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);
        return;
    }
    if (self.completion) {
        completionHandler(SpeechError(@"The voice is still generating the previous passage."));
        return;
    }
    self.completion = completionHandler;
    self.renderError = nil;
    if (![self.synthesizer startSpeakingString:text toURL:url]) {
        [self finishWithError:SpeechError(@"The selected voice could not start generating speech.")];
    }
}

- (void)speechSynthesizer:(NSSpeechSynthesizer *)sender didEncounterErrorAtIndex:(NSUInteger)index
                 ofString:(NSString *)text message:(NSString *)message {
    if (!self.cancelled) self.renderError = SpeechError(message);
}

- (void)speechSynthesizer:(NSSpeechSynthesizer *)sender didFinishSpeaking:(BOOL)finished {
    NSError *error = self.renderError;
    if (!finished && !error) error = SpeechError(@"Speech generation stopped before the text was complete.");
    [self finishWithError:error];
}

- (void)finishWithError:(NSError *)error {
    void (^completion)(NSError *) = self.completion;
    // Clear the stored callback before calling out so a synchronous follow-up write can acquire the
    // slot.
    self.completion = nil;
    if (completion) completion(error);
}

- (void)cancel {
    self.cancelled = YES;
    self.renderError = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
    // AppKit can omit its finish callback and keep writing after stopSpeaking. The
    // caller bounds each passage. Let its real completion release the scratch file.
}

@end

#pragma clang diagnostic pop
