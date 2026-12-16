#pragma once
#import <AppKit/AppKit.h>
#import "WindowLink.hpp"
#import "../../AUdit/PlugIns/Interface/PluginDisplayReader.h"

// Commands and bindings are exchanged with the document app through private
// per-insert sidecars. All accesses here are on the helper's AppKit thread.
@interface AUHostShortcuts : NSObject
@property(nonatomic, weak) NSWindow* window;
@property(nonatomic, weak) NSWindow* shortcutWindow;
@property(nonatomic, strong) NSURL* inventory;
@property(nonatomic, strong) AUHostWindowLink* windowLink;
@property(nonatomic, strong) NSURL* bindingURL;
@property(nonatomic, strong) NSMutableDictionary<NSString*, NSMutableDictionary<NSString*, BOOL (^)(void)>*>* actions;
@property(nonatomic, copy) NSArray<NSDictionary*>* bindings;
@property(nonatomic, copy) NSArray<NSDictionary*>* published;
@property(nonatomic, strong) id monitor;
@property(nonatomic, strong) NSTimer* timer;
@property(nonatomic) BOOL vendor;
- (instancetype)initWithWindow:(NSWindow*)window settings:(NSURL*)url vendor:(BOOL)vendor;
- (void)add:(NSString*)name action:(NSString*)action perform:(BOOL (^)(void))perform;
- (void)start;
- (void)stop;
@end

@implementation AUHostShortcuts
- (instancetype)initWithWindow:(NSWindow*)window settings:(NSURL*)url vendor:(BOOL)isVendor {
    self = [super init];
    if (self) {
        self.window = window;
        self.windowLink = [[AUHostWindowLink alloc] initWithWindow:window settings:url];
        self.inventory = [url URLByAppendingPathExtension:@"controls"];
        self.bindingURL = [url URLByAppendingPathExtension:@"shortcuts"];
        self.actions = [NSMutableDictionary dictionary];
        self.vendor = isVendor;
    }
    return self;
}

- (void)add:(NSString*)name action:(NSString*)action perform:(BOOL (^)(void))perform {
    if (!self.actions[name]) self.actions[name] = [NSMutableDictionary dictionary];
    self.actions[name][action] = [perform copy];
}

- (void)collectVendorControls:(id)element parent:(NSString*)group visited:(NSHashTable*)visited
                      counts:(NSMutableDictionary<NSString*, NSNumber*>*)counts depth:(NSUInteger)depth {
    // | [visited containsObject:element]|Vendor accessibility trees can contain cycles or
    // unexpected depth. Limit traversal by identity, size and depth before collecting actions.
    if (!element || [visited containsObject:element] || visited.count > 16384 || depth > 64) return;
    [visited addObject:element];
    NSString* role = [element respondsToSelector:@selector(accessibilityRole)] ? [element accessibilityRole] : nil;
    NSString* name = [element respondsToSelector:@selector(accessibilityIdentifier)] ? [element accessibilityIdentifier] : nil;
    if (!name.length && [element respondsToSelector:@selector(accessibilityLabel)]) name = [element accessibilityLabel];
    if (!name.length && [element respondsToSelector:@selector(accessibilityTitle)]) name = [element accessibilityTitle];
    NSString* joined = name.length ? [group stringByAppendingFormat:@" › %@", name] : group;
    if ([role isEqual:NSAccessibilityGroupRole] || [role isEqual:NSAccessibilityRowRole]) group = joined;
    BOOL adjustable = [role isEqual:NSAccessibilitySliderRole] || [role isEqual:NSAccessibilityIncrementorRole] || [role isEqual:NSAccessibilityScrollBarRole];
    BOOL press = [@[NSAccessibilityButtonRole, NSAccessibilityCheckBoxRole, NSAccessibilityRadioButtonRole,
                    NSAccessibilityPopUpButtonRole, NSAccessibilityMenuButtonRole, NSAccessibilityDisclosureTriangleRole,
                    NSAccessibilityLinkRole, NSAccessibilityMenuItemRole] containsObject:role ?: @""];
    BOOL focus = adjustable || [@[NSAccessibilityTextFieldRole, NSAccessibilityTextAreaRole, NSAccessibilityComboBoxRole,
                                 NSAccessibilityRowRole, NSAccessibilityListRole, NSAccessibilityTableRole] containsObject:role ?: @""];
    if (press || focus) {
        NSString* base = name.length ? joined : [group stringByAppendingFormat:@" › %@", role];
        NSInteger number = counts[base].integerValue + 1;
        counts[base] = @(number);
        NSString* control = number == 1 ? base : [base stringByAppendingFormat:@" (%ld)", (long)number];
        __weak id target = element;
        BOOL (^enabled)(id) = ^BOOL(id item) {
            return item && (![item respondsToSelector:@selector(isAccessibilityEnabled)] || [item isAccessibilityEnabled]);
        };
        if (press && [element respondsToSelector:@selector(accessibilityPerformPress)])
            [self add:control action:@"Activate" perform:^BOOL { id item = target; return enabled(item) && [item accessibilityPerformPress]; }];
        if (adjustable && [element respondsToSelector:@selector(accessibilityPerformIncrement)])
            [self add:control action:@"Increase" perform:^BOOL { id item = target; return enabled(item) && [item accessibilityPerformIncrement]; }];
        if (adjustable && [element respondsToSelector:@selector(accessibilityPerformDecrement)])
            [self add:control action:@"Decrease" perform:^BOOL { id item = target; return enabled(item) && [item accessibilityPerformDecrement]; }];
        if (focus && [element respondsToSelector:@selector(setAccessibilityFocused:)])
            [self add:control action:@"Focus" perform:^BOOL {
                id item = target;
                if (!enabled(item)) return NO;
                [item setAccessibilityFocused:YES];
                return [item isAccessibilityFocused];
            }];
    }
    if ([element respondsToSelector:@selector(accessibilityChildren)]) {
        for (id child in [element accessibilityChildren]) [self collectVendorControls:child parent:group visited:visited counts:counts depth:depth + 1];
    }
}

- (void)refresh {
    NSWindow* sheet = self.window.attachedSheet;
    BOOL displaySheet = [AUPluginDisplayReader isDisplaySheet:sheet];
    self.shortcutWindow = displaySheet ? sheet : self.window;
    if (self.vendor) {
        [self.actions removeAllObjects];
        [self collectVendorControls:self.shortcutWindow.contentView parent:displaySheet ? @"Display Text" : @"Vendor" visited:[NSHashTable hashTableWithOptions:NSHashTableObjectPointerPersonality]
                            counts:[NSMutableDictionary dictionary] depth:0];
    }
    __weak NSWindow* window = self.window;
    if (self.vendor) {
        [self add:@"Read Plug-in Display" action:@"Choose" perform:^BOOL { return [AUPluginDisplayReader readWindow:window]; }];
    }
    [self add:@"Close Editor" action:@"Choose" perform:^BOOL {
        if (!window.isVisible || window.attachedSheet) return NO;
        [window performClose:nil]; return YES;
    }];
    [self.windowLink refresh];
    __weak AUHostWindowLink* link = self.windowLink;
    for (NSMenuItem* item in self.windowLink.windowMenu.submenu.itemArray) {
        [self add:item.title action:@"Choose" perform:^BOOL { return [link requestCommand:item]; }];
    }
    NSMutableArray* controls = [NSMutableArray array];
    for (NSString* name in [self.actions.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSArray* verbs = [self.actions[name].allKeys sortedArrayUsingSelector:@selector(compare:)];
        [controls addObject:@{@"name":name, @"actions":verbs}];
    }
    if (![controls isEqual:self.published]) {
        NSData* data = [NSJSONSerialization dataWithJSONObject:controls options:0 error:nil];
        if (data && [data writeToURL:self.inventory options:NSDataWritingAtomic error:nil]) self.published = controls;
    }
    NSData* data = [NSData dataWithContentsOfURL:self.bindingURL];
    id list = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    self.bindings = [list isKindOfClass:NSArray.class] ? list : @[];
}

- (NSDictionary*)bindingForEvent:(NSEvent*)event duringTextEntry:(BOOL)editing {
    NSEventModifierFlags flags = event.modifierFlags;
    unsigned modifiers = (flags & NSEventModifierFlagCommand ? 1 : 0) | (flags & NSEventModifierFlagShift ? 2 : 0)
                       | (flags & NSEventModifierFlagOption ? 4 : 0) | (flags & NSEventModifierFlagControl ? 8 : 0);
    NSString* baseKey = (flags & NSEventModifierFlagFunction) ? nil : [event charactersByApplyingModifiers:0].lowercaseString;
    BOOL hasSymbolModifier = (flags & (NSEventModifierFlagShift | NSEventModifierFlagOption)) != 0;
    BOOL canProduceSymbol = !editing && hasSymbolModifier && !(flags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagFunction));
    NSString* symbol = canProduceSymbol ? event.characters.lowercaseString : nil;
    NSDictionary* symbolBinding = nil;
    // The document app publishes only permitted assignments, including confirmed VoiceOver chords.
    // A key with an explicit modifier assignment takes precedence over the symbol it types.
    for (NSDictionary* binding in self.bindings) {
        if (![binding isKindOfClass:NSDictionary.class] || (editing && ![binding[@"availableDuringTextEntry"] boolValue])) continue;
        if ([binding[@"isUnmodifiedSymbol"] boolValue] && [symbol isEqual:binding[@"key"]]) symbolBinding = binding;
        if (modifiers != [binding[@"modifiers"] unsignedIntValue]) continue;
        NSNumber* code = binding[@"keyCode"];
        if ([code isKindOfClass:NSNumber.class] ? event.keyCode == code.unsignedShortValue : [baseKey isEqual:binding[@"key"]]) {
            return binding;
        }
    }
    return symbolBinding;
}

- (void)start {
    [self refresh];
    __weak AUHostShortcuts* weakSelf = self;
    self.timer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer* timer) { [weakSelf refresh]; }];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSModalPanelRunLoopMode];
    self.monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent*(NSEvent* event) {
        AUHostShortcuts* owner = weakSelf;
        NSWindow* window = owner.window;
        NSWindow* sheet = window.attachedSheet;
        if (sheet && ![AUPluginDisplayReader isDisplaySheet:sheet]) return event;
        NSWindow* active = sheet ?: window;
        if (!active || active != owner.shortcutWindow || NSApp.keyWindow != active || event.window != active) return event;
        id responder = active.firstResponder;
        if ([responder respondsToSelector:@selector(hasMarkedText)] && [responder hasMarkedText]) return event;
        NSString* role = [responder respondsToSelector:@selector(accessibilityRole)] ? [responder accessibilityRole] : nil;
        BOOL editing = [responder isKindOfClass:NSText.class] || [role isEqual:NSAccessibilityTextFieldRole] || [role isEqual:NSAccessibilityTextAreaRole];
        NSDictionary* binding = [owner bindingForEvent:event duringTextEntry:editing];
        if (!binding) return event;
        BOOL (^action)(void) = owner.actions[binding[@"name"]][binding[@"action"]];
        if (action && (event.isARepeat || action())) return nil;
        return event;
    }];
}

- (void)stop {
    [self.timer invalidate];
    [self.windowLink stop];
    if (self.monitor) [NSEvent removeMonitor:self.monitor];
    [NSFileManager.defaultManager removeItemAtURL:self.inventory error:nil];
    [self.actions removeAllObjects];
}
@end
