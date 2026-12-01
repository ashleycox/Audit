#import "PluginDisplayReader.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <Vision/Vision.h>
#import <objc/runtime.h>

static char readerKey;
static NSString *const progressIdentifier = @"AUdit.Surface.Plug-in Display Recognition";
static NSString *const resultIdentifier = @"AUdit.Surface.Plug-in Display Text";

@interface AUPluginDisplayReader ()
@property(nonatomic, weak) NSWindow *window;
@property(nonatomic, strong) NSButton *button;
@property(nonatomic) BOOL reading;
@property(nonatomic, strong) VNRecognizeTextRequest *request;
@property(nonatomic, strong) NSAlert *progress;
@property(nonatomic, copy) NSArray<NSString *> *lines;
@property(nonatomic, copy) NSString *recognitionError;
@end

@implementation AUPluginDisplayReader

+ (void)installInWindow:(NSWindow *)window {
    if (objc_getAssociatedObject(window, &readerKey)) return;
    AUPluginDisplayReader *reader = [AUPluginDisplayReader new];
    reader.window = window;
    objc_setAssociatedObject(window, &readerKey, reader, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSString *label = @"Read Plug-in Display";
    NSImage *symbol = [NSImage imageWithSystemSymbolName:@"text.viewfinder" accessibilityDescription:label];
    NSButton *button = [NSButton buttonWithImage:symbol target:reader action:@selector(read:)];
    button.bezelStyle = NSBezelStyleToolbar;
    button.toolTip = label;
    [button setAccessibilityLabel:label];
    [button setAccessibilityIdentifier:@"plugin.readDisplay"];
    button.frame = NSMakeRect(0, 0, 36, 24);
    reader.button = button;
    NSTitlebarAccessoryViewController *accessory = [NSTitlebarAccessoryViewController new];
    accessory.layoutAttribute = NSLayoutAttributeRight;
    accessory.view = button;
    [window addTitlebarAccessoryViewController:accessory];
}

+ (BOOL)canReadWindow:(NSWindow *)window {
    AUPluginDisplayReader *reader = window ? objc_getAssociatedObject(window, &readerKey) : nil;
    return reader != nil && !reader.reading && window.attachedSheet == nil && !window.isMiniaturized;
}

+ (BOOL)isDisplaySheet:(NSWindow *)sheet {
    return [sheet.identifier isEqual:progressIdentifier] || [sheet.identifier isEqual:resultIdentifier];
}

+ (BOOL)readWindow:(NSWindow *)window {
    if (![self canReadWindow:window]) return NO;
    AUPluginDisplayReader *reader = objc_getAssociatedObject(window, &readerKey);
    [reader read:nil];
    return YES;
}

- (void)read:(id)sender {
    NSWindow *window = self.window;
    if (!window || self.reading || window.attachedSheet) return;
    self.reading = YES;
    self.button.enabled = NO;
    if (!window.isVisible) { [self captureView]; return; }

    // Only request content available to this process without Screen Recording permission.
    // Capturing the composited window also includes remote Audio Unit views and Metal surfaces.
    CGWindowID number = (CGWindowID)window.windowNumber;
    NSRect viewRect = [window.contentView convertRect:window.contentView.bounds toView:nil];
    CGSize windowSize = window.frame.size;
    [SCShareableContent getCurrentProcessShareableContentWithCompletionHandler:^(SCShareableContent *content, NSError *error) {
        SCWindow *target = nil;
        for (SCWindow *candidate in content.windows) {
            if (candidate.windowID == number && (!candidate.owningApplication || candidate.owningApplication.processID == NSProcessInfo.processInfo.processIdentifier)) {
                target = candidate; break;
            }
        }
        // Some vendor windows have no compositor entry. Fall back to rasterizing their hosted
        // AppKit view on the main thread.
        if (!target) { dispatch_async(dispatch_get_main_queue(), ^{ [self captureView]; }); return; }
        SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:target];
        SCStreamConfiguration *config = [SCStreamConfiguration new];
        config.showsCursor = NO;
        config.ignoreShadowsSingleWindow = YES;
        config.includeChildWindows = NO;
        config.width = MAX(1, (NSInteger)lrint(windowSize.width * filter.pointPixelScale));
        config.height = MAX(1, (NSInteger)lrint(windowSize.height * filter.pointPixelScale));
        [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef image, NSError *failure) {
            if (!image) { dispatch_async(dispatch_get_main_queue(), ^{ [self captureView]; }); return; }
            CGFloat scaleX = CGImageGetWidth(image) / windowSize.width, scaleY = CGImageGetHeight(image) / windowSize.height;
            CGRect crop = CGRectMake(NSMinX(viewRect) * scaleX, (windowSize.height - NSMaxY(viewRect)) * scaleY,
                                     NSWidth(viewRect) * scaleX, NSHeight(viewRect) * scaleY);
            CGImageRef vendor = CGImageCreateWithImageInRect(image, crop);
            if (vendor) { [self recogniseImage:vendor]; CGImageRelease(vendor); }
            else { dispatch_async(dispatch_get_main_queue(), ^{ [self captureView]; }); }
        }];
    }];
}

- (void)captureView {
    NSView *view = self.window.contentView;
    if (!view) { [self finish:nil error:nil]; return; }
    CGImageRef image = [AUPluginDisplayReader copyImageOfView:view];
    if (image) { [self recogniseImage:image]; CGImageRelease(image); }
    else [self finish:nil error:@"The vendor view could not be captured."];
}

+ (CGImageRef)copyImageOfView:(NSView *)view {
    [view layoutSubtreeIfNeeded];
    if (NSIsEmptyRect(view.bounds)) return NULL;
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    if (bitmap) [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    return bitmap.CGImage ? CGImageRetain(bitmap.CGImage) : NULL;
}

+ (void)recogniseTextInView:(NSView *)view completion:(void (^)(NSArray<NSString *> *, NSString *))completion {
    CGImageRef image = [self copyImageOfView:view];
    if (!image) { completion(@[], @"The vendor view could not be captured."); return; }
    [self recogniseImage:image request:[VNRecognizeTextRequest new] completion:completion];
    CGImageRelease(image);
}

- (void)recogniseImage:(CGImageRef)image {
    CGImageRetain(image);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *window = self.window;
        if (!window.isVisible || window.attachedSheet) {
            CGImageRelease(image);
            [self finish:nil error:nil];
            return;
        }
        VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
        self.request = request;
        NSAlert *progress = [NSAlert new];
        self.progress = progress;
        progress.window.identifier = progressIdentifier;
        progress.messageText = @"Reading Plug-in Display";
        progress.informativeText = @"Recognising text in the current vendor editor…";
        [[progress addButtonWithTitle:@"Cancel"] setKeyEquivalent:@"\033"];
        [progress beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
            self.progress = nil;
            self.request = nil;
            if (response == NSModalResponseStop) {
                [self finish:self.lines error:self.recognitionError];
            } else {
                [request cancel];
                self.reading = NO;
                self.button.enabled = YES;
            }
            self.lines = nil;
            self.recognitionError = nil;
        }];
        [AUPluginDisplayReader recogniseImage:image request:request completion:^(NSArray<NSString *> *lines, NSString *error) {
            if (self.request != request) return;
            self.lines = lines;
            self.recognitionError = error;
            [window endSheet:progress.window returnCode:NSModalResponseStop];
        }];
        CGImageRelease(image);
    });
}

+ (void)recogniseImage:(CGImageRef)image request:(VNRecognizeTextRequest *)request completion:(void (^)(NSArray<NSString *> *, NSString *))completion {
    request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    request.automaticallyDetectsLanguage = YES;
    // Preserve parameter names, units and abbreviations as printed by the plug-in.
    request.usesLanguageCorrection = NO;
    CGImageRetain(image);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:image options:@{}];
        NSError *error = nil;
        BOOL success = [handler performRequests:@[request] error:&error];
        CGImageRelease(image);
        NSArray<VNRecognizedTextObservation *> *ordered = [request.results sortedArrayUsingComparator:^NSComparisonResult(VNRecognizedTextObservation *a, VNRecognizedTextObservation *b) {
            double ay = round(CGRectGetMidY(a.boundingBox) * 50), by = round(CGRectGetMidY(b.boundingBox) * 50);
            if (ay != by) return ay > by ? NSOrderedAscending : NSOrderedDescending;
            return [@(CGRectGetMinX(a.boundingBox)) compare:@(CGRectGetMinX(b.boundingBox))];
        }];
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        for (VNRecognizedTextObservation *observation in ordered) {
            NSString *line = [observation topCandidates:1].firstObject.string;
            if (line.length) [lines addObject:line];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(lines, success ? nil : error.localizedDescription); });
    });
}

- (void)finish:(NSArray<NSString *> *)lines error:(NSString *)error {
    self.reading = NO;
    self.button.enabled = YES;
    NSWindow *window = self.window;
    if (!window.isVisible || window.attachedSheet) return;
    [[AUPluginDisplayReader resultForLines:lines ?: @[] error:error] beginSheetModalForWindow:window completionHandler:nil];
}

+ (NSAlert *)resultForLines:(NSArray<NSString *> *)lines error:(NSString *)error {
    NSAlert *alert = [NSAlert new];
    alert.window.identifier = resultIdentifier;
    NSTextView *focus = nil;
    alert.messageText = @"Plug-in Display Text";
    [alert addButtonWithTitle:@"Close"];
    if (error || !lines.count) {
        alert.informativeText = error ?: @"No text was recognised in this plug-in display.";
    } else {
        alert.informativeText = @"Recognised text from the current display.";
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 384, 192)];
        scroll.hasVerticalScroller = YES;
        scroll.borderType = NSBezelBorder;
        NSTextView *text = [[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
        text.editable = NO;
        text.selectable = YES;
        text.verticallyResizable = YES;
        text.autoresizingMask = NSViewWidthSizable;
        text.textContainer.widthTracksTextView = YES;
        text.textContainerInset = NSMakeSize(6, 6);
        text.font = [NSFont preferredFontForTextStyle:NSFontTextStyleBody options:@{}];
        [text setAccessibilityLabel:@"Recognised plug-in text"];
        text.string = [lines componentsJoinedByString:@"\n"];
        scroll.documentView = text;
        alert.accessoryView = scroll;
        focus = text;
    }
    [alert layout];
    if (focus) alert.window.initialFirstResponder = focus;
    return alert;
}
@end
