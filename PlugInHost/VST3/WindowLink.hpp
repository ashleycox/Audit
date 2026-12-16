#pragma once
#import <AppKit/AppKit.h>
#import <unistd.h>

// Only the app knows the document. The helper owns the vendor view, its
// dimensions and its modal event loop. A fresh instance ID prevents a
// delayed message for a closed editor moving the next one on this insert.
@interface AUHostWindowLink : NSObject <NSMenuItemValidation>
@property(nonatomic, weak) NSWindow* window;
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* instance;
@property(nonatomic, copy) NSString* lastAction;
@property(nonatomic, strong) NSURL* status;
@property(nonatomic, strong) NSURL* response;
@property(nonatomic, copy) NSDictionary* published;
@property(nonatomic, copy) NSDictionary* request;
@property(nonatomic, strong) NSMenuItem* windowMenu;
- (instancetype)initWithWindow:(NSWindow*)window settings:(NSURL*)url;
- (void)refresh;
- (BOOL)requestCommand:(NSMenuItem*)item;
- (void)stop;
@end

@implementation AUHostWindowLink
- (instancetype)initWithWindow:(NSWindow*)window settings:(NSURL*)url {
    self = [super init];
    if (self) {
        self.window = window;
        if (!(window.collectionBehavior & (NSWindowCollectionBehaviorFullScreenPrimary | NSWindowCollectionBehaviorFullScreenNone))) {
            window.collectionBehavior |= NSWindowCollectionBehaviorFullScreenAuxiliary;
        }
        self.title = window.title;
        self.instance = NSUUID.UUID.UUIDString;
        self.status = [url URLByAppendingPathExtension:@"window"];
        self.response = [url URLByAppendingPathExtension:@"document"];
    }
    return self;
}

- (void)publish {
    NSRect frame = self.window.frame;
    NSMutableDictionary* report = [@{@"instance":self.instance, @"x":@(frame.origin.x), @"y":@(frame.origin.y),
                                     @"width":@(frame.size.width), @"height":@(frame.size.height)} mutableCopy];
    if (self.request) [report addEntriesFromDictionary:self.request];
    if ([report isEqual:self.published]) return;
    NSData* data = [NSJSONSerialization dataWithJSONObject:report options:0 error:nil];
    if (data && [data writeToURL:self.status options:NSDataWritingAtomic error:nil]) self.published = report;
}

- (void)installMenu {
    if (self.windowMenu || !NSApp.mainMenu) return;
    self.windowMenu = [[NSMenuItem alloc] initWithTitle:@"Window" action:nil keyEquivalent:@""];
    self.windowMenu.submenu = [[NSMenu alloc] initWithTitle:@"Window"];
    [NSApp.mainMenu addItem:self.windowMenu];
    for (NSArray<NSString*>* pair in @[@[@"Bring Related Windows Forward", @"bringRelatedWindows"],
                                      @[@"Return to Document", @"returnToDocument"],
                                      @[@"Arrange Related Windows on This Screen", @"arrangeRelatedWindows"]]) {
        NSMenuItem* item = [self.windowMenu.submenu addItemWithTitle:pair[0] action:@selector(performCommand:) keyEquivalent:@""];
        item.representedObject = pair[1];
        item.target = self;
    }
}

- (void)refresh {
    [self publish];
    NSNumber* size = nil;
    if (![self.response getResourceValue:&size forKey:NSURLFileSizeKey error:nil] || size.unsignedLongLongValue > 16384) return;
    NSData* data = [NSData dataWithContentsOfURL:self.response];
    id reply = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![reply isKindOfClass:NSDictionary.class] || ![self.instance isEqual:reply[@"instance"]]) return;
    NSWindow* window = self.window;
    if ([reply[@"close"] isEqual:@YES]) {
        // Closing the owning project dismisses the associated live editor.
        if (window.attachedSheet) [window endSheet:window.attachedSheet];
        [window close];
        return;
    }
    NSString* name = reply[@"document"];
    if (![name isKindOfClass:NSString.class] || !name.length) return;
    NSString* title = [NSString stringWithFormat:@"%@ · %@", self.title, name];
    if (![window.title isEqual:title]) window.title = title;
    [self installMenu];

    // Moving the frame origin preserves the size negotiated with IPlugView.
    NSString* action = reply[@"action"];
    if (![action isKindOfClass:NSString.class] || [self.lastAction isEqual:action]) return;
    self.lastAction = action;
    NSNumber *x = reply[@"x"], *y = reply[@"y"];
    if ([x isKindOfClass:NSNumber.class] && [y isKindOfClass:NSNumber.class] &&
        fabs(x.doubleValue) <= 1000000 && fabs(y.doubleValue) <= 1000000) {
        [window setFrameOrigin:NSMakePoint(x.doubleValue, y.doubleValue)];
    }
    if ([reply[@"front"] isEqual:@YES]) [window orderFrontRegardless];
}

// The helper uses an application-modal loop for its one editor. Only
// that editor may issue a request, never a sheet attached to it.
- (BOOL)worksWhenModal { return YES; }

- (BOOL)validateMenuItem:(NSMenuItem*)item {
    return self.window && !self.window.attachedSheet && self.windowMenu && item.menu == self.windowMenu.submenu;
}

- (BOOL)requestCommand:(NSMenuItem*)item {
    if (![self validateMenuItem:item]) return NO;
    self.request = @{@"requestID":NSUUID.UUID.UUIDString, @"command":item.representedObject};
    if ([item.representedObject isEqual:@"returnToDocument"]) {
        NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:getppid()];
        if (app) [NSApp yieldActivationToApplication:app];
    }
    [self publish];
    return YES;
}

- (void)performCommand:(NSMenuItem*)item { [self requestCommand:item]; }

- (void)stop {
    [self.windowMenu.menu removeItem:self.windowMenu];
    [NSFileManager.defaultManager removeItemAtURL:self.status error:nil];
}
@end
