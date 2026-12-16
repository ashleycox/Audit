#pragma once
#include "Module.hpp"
#include "EditorShortcuts.hpp"

namespace AuditHost {
class Frame final : public HostObject<IPlugFrame, IPlugFrame_iid> {
public:
    __weak NSWindow* window;
    explicit Frame(NSWindow* window) : window(window) {}
    tresult PLUGIN_API resizeView(IPlugView* view, ViewRect* rect) override {
        if (!view || !rect || rect->getWidth() < 1 || rect->getHeight() < 1) return kInvalidArgument;
        [window setContentSize:NSMakeSize(rect->getWidth(), rect->getHeight())];
        // After adjusting the host window, tell the plug-in the size it should use for its embedded
        // view.
        return view->onSize(rect);
    }
};
}

@interface AUHostPanelDelegate : NSObject <NSWindowDelegate> {
@public
    AuditHost::Instance* plugin;
    Steinberg::IPlugView* vendor;
}
@end

@implementation AUHostPanelDelegate
- (void)windowWillClose:(NSNotification*)notification { [NSApp stopModal]; }
- (void)windowDidBecomeKey:(NSNotification*)notification { if (vendor) vendor->onFocus(true); }
- (void)windowDidResignKey:(NSNotification*)notification { if (vendor) vendor->onFocus(false); }
@end

/// The generic editor and the plug-in's own view are separate. Only the
/// generic editor creates controls. Keep its spelling while editing and
/// publish a normalized value only if the controller accepts it.
@interface AUHostParameterList : NSStackView
@end

@implementation AUHostParameterList
// A short list starts at the top even after enlarging the window.
- (BOOL)isFlipped { return YES; }
@end

@interface AUHostParameterSlider : NSSlider <NSTextFieldDelegate> {
@public
    AuditHost::Instance* plugin;
}
@property(nonatomic) double opening;
@property(nonatomic) int32_t steps;
@property(nonatomic, strong) NSTextField* entry;
@property(nonatomic, strong) NSTextField* warning;
@property(nonatomic, weak) NSStackView* list;
@property(nonatomic, strong) NSButton* resetButton;
- (void)refresh;
- (void)adjust:(id)sender;
- (BOOL)changeBy:(NSInteger)direction;
- (void)reset:(id)sender;
@end

@implementation AUHostParameterSlider
- (NSString*)displayedValue {
    using namespace Steinberg;
    auto param = static_cast<Vst::ParamID>(self.tag);
    Vst::String128 text{};
    if (plugin->controller->getParamStringByValue(param, self.doubleValue, text) == kResultOk && text[0])
        return AuditHost::text(text);
    double plain = plugin->controller->normalizedParamToPlain(param, self.doubleValue);
    return [NSString localizedStringWithFormat:@"%.10g", plain];
}

- (void)setWarningVisible:(BOOL)visible {
    if (self.warning.hidden == !visible) return;
    self.warning.hidden = !visible;
    // The stack is the scroll view's document view. Refit it when an
    // inline error adds or removes a row without changing keyboard focus.
    NSStackView* list = self.list;
    if (list) {
        [list setFrameSize:NSMakeSize(list.frame.size.width, list.fittingSize.height)];
        if (visible) [self.warning scrollRectToVisible:self.warning.bounds];
        else [self scrollRectToVisible:self.bounds];
    }
}

- (void)refresh {
    [self setWarningVisible:NO];
    NSString* label = [self displayedValue];
    self.entry.stringValue = label;
    [self setAccessibilityValueDescription:label];
    self.resetButton.enabled = self.enabled && self.doubleValue != self.opening;
}

- (void)reject {
    [self setWarningVisible:YES];
    self.resetButton.enabled = self.enabled;
}

- (void)publish:(double)value typing:(BOOL)typing {
    using namespace Steinberg;
    if (!self.enabled || !std::isfinite(value) || value < 0 || value > 1) { [self reject]; return; }
    auto param = static_cast<Vst::ParamID>(self.tag);
    if (self.steps > 0) value = std::round(value * self.steps) / self.steps;
    if (plugin->controller->setParamNormalized(param, value) != kResultOk) {
        self.doubleValue = plugin->controller->getParamNormalized(param);
        [self reject];
        return;
    }
    plugin->handler->performEdit(param, value);
    self.doubleValue = value;
    if (typing) {
        [self setWarningVisible:NO];
        self.resetButton.enabled = self.doubleValue != self.opening;
        [self setAccessibilityValueDescription:[self displayedValue]];
    } else { [self refresh]; }
}

// The field and slider represent the same parameter. Leave one control
// in the reading order. If a shortcut or Tab focuses the slider directly,
// keep it available to the accessibility focus until the user moves on.
- (BOOL)becomeFirstResponder {
    if (![super becomeFirstResponder]) return NO;
    [self setAccessibilityElement:YES];
    [self.cell setAccessibilityElement:YES];
    return YES;
}

- (BOOL)resignFirstResponder {
    if (![super resignFirstResponder]) return NO;
    [self setAccessibilityElement:NO];
    [self.cell setAccessibilityElement:NO];
    return YES;
}

- (BOOL)changeBy:(NSInteger)direction {
    if (!self.enabled) return NO;
    const double increment = self.steps > 0 ? 1.0 / self.steps : 0.01;
    self.doubleValue = std::clamp(self.doubleValue + direction * increment, 0.0, 1.0);
    return [self sendAction:self.action to:self.target];
}

- (void)adjust:(id)sender { [self publish:self.doubleValue typing:NO]; }
- (void)reset:(id)sender { [self publish:self.opening typing:NO]; }

- (void)controlTextDidChange:(NSNotification*)notification {
    if (!self.enabled || [(NSTextView*)self.entry.currentEditor hasMarkedText]) return;
    NSString* spelling = [self.entry.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!spelling.length || spelling.length >= 128) { [self reject]; return; }
    using namespace Steinberg;
    auto param = static_cast<Vst::ParamID>(self.tag);
    Vst::String128 words{};
    [spelling getCharacters:reinterpret_cast<unichar*>(words) range:NSMakeRange(0, spelling.length)];
    double value = 0;
    if (plugin->controller->getParamValueByString(param, words, value) != kResultOk) {
        // Some controllers implement the plain-value conversion only.
        // Reject partial scans and out-of-range numbers before converting,
        // since controllers may clamp an invalid value to an endpoint.
        NSScanner* scanner = [NSScanner scannerWithString:spelling];
        scanner.locale = NSLocale.currentLocale;
        double plain = 0;
        double first = plugin->controller->normalizedParamToPlain(param, 0);
        double last = plugin->controller->normalizedParamToPlain(param, 1);
        if (![scanner scanDouble:&plain] || !scanner.atEnd || !std::isfinite(plain) ||
            plain < std::min(first, last) || plain > std::max(first, last)) { [self reject]; return; }
        value = plugin->controller->plainParamToNormalized(param, plain);
    }
    [self publish:value typing:YES];
}

- (void)controlTextDidEndEditing:(NSNotification*)notification {
    if (self.warning.hidden) [self refresh];
}
@end

namespace AuditHost {
inline void addParameters(NSWindow* window, Instance& plugin, AUHostShortcuts* shortcuts) {
    NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:window.contentView.bounds];
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NSStackView* list = [[AUHostParameterList alloc] initWithFrame:scroll.contentView.bounds];
    list.autoresizingMask = NSViewWidthSizable;
    list.orientation = NSUserInterfaceLayoutOrientationVertical;
    list.alignment = NSLayoutAttributeLeading;
    list.spacing = 10;
    list.edgeInsets = NSEdgeInsetsMake(16, 16, 16, 16);

    auto count = plugin.controller->getParameterCount();
    for (int32 i = 0; i < count; ++i) {
        ParameterInfo info{};
        // Skip hidden parameters in the generic editor. Visible rows keep the parameter IDs
        // supplied by the controller.
        if (plugin.controller->getParameterInfo(i, info) != kResultOk || (info.flags & ParameterInfo::kIsHidden)) continue;
        NSString* title = text(info.title);
        if (!title.length) title = [NSString stringWithFormat:@"Parameter %u", info.id];
        NSString* units = text(info.units);
        if (units.length) title = [title stringByAppendingFormat:@" (%@)", units];
        NSTextField* name = [NSTextField wrappingLabelWithString:title];
        const auto value = plugin.controller->getParamNormalized(info.id);
        if (!std::isfinite(value) || value < 0 || value > 1) continue;
        AUHostParameterSlider* slider = [[AUHostParameterSlider alloc] initWithFrame:NSZeroRect];
        slider->plugin = &plugin;
        slider.minValue = 0;
        slider.maxValue = 1;
        slider.doubleValue = value;
        slider.opening = value;
        slider.steps = info.stepCount;
        slider.target = slider;
        slider.action = @selector(adjust:);
        slider.enabled = !(info.flags & ParameterInfo::kIsReadOnly);
        slider.continuous = YES;
        if (info.stepCount > 0 && info.stepCount <= 128) {
            slider.numberOfTickMarks = info.stepCount + 1;
            slider.allowsTickMarkValuesOnly = YES;
        }
        slider.tag = info.id;
        // Preserve existing bindings even if the displayed name gains a unit.
        NSString* key = [NSString stringWithFormat:@"%@ [%u]", text(info.title), info.id];
        [slider setAccessibilityIdentifier:key];
        [name setAccessibilityElement:NO];
        [name.cell setAccessibilityElement:NO];
        [slider setAccessibilityElement:NO];
        [slider.cell setAccessibilityElement:NO];
        // A hidden NSSlider otherwise leaves its knob exposed as a
        // separate, unnamed value indicator. The control exposes its
        // slider role only while keyboard focus is on it.
        [slider.cell setAccessibilityChildren:@[]];
        [slider setAccessibilityRole:NSAccessibilitySliderRole];
        NSMutableArray<NSAccessibilityCustomAction*>* adjustments = [NSMutableArray array];
        if (slider.enabled) {
            __weak AUHostParameterSlider* target = slider;
            for (NSNumber* sign in @[@(-1), @1]) {
                NSString* action = sign.intValue > 0 ? @"Increase" : @"Decrease";
                BOOL (^change)(void) = ^BOOL { return [target changeBy:sign.integerValue]; };
                [shortcuts add:key action:action perform:change];
                [adjustments addObject:[[NSAccessibilityCustomAction alloc] initWithName:action handler:change]];
            }
            [shortcuts add:key action:@"Focus" perform:^BOOL {
                NSSlider* knob = target;
                if (!knob || ![window makeFirstResponder:knob]) return NO;
                [knob scrollRectToVisible:knob.bounds];
                return YES;
            }];
        }
        [slider setAccessibilityLabel:title];
        [slider.cell setAccessibilityLabel:title];
        NSTextField* field = [NSTextField textFieldWithString:@""];
        field.enabled = slider.enabled;
        field.delegate = slider;
        field.alignment = NSTextAlignmentRight;
        field.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.systemFontSize weight:NSFontWeightRegular];
        [field setAccessibilityLabel:title];
        [field setAccessibilityCustomActions:adjustments];
        [field.cell setAccessibilityLabel:title];
        [field.cell setAccessibilityCustomActions:adjustments];
        NSString* entryKey = [key stringByAppendingString:@" Value"];
        [field setAccessibilityIdentifier:entryKey];
        slider.entry = field;
        NSString* resetKey = [@"Reset " stringByAppendingString:key];
        NSButton* reset = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"arrow.counterclockwise"
                                                           accessibilityDescription:@"Reset"] target:slider action:@selector(reset:)];
        reset.bordered = NO;
        reset.toolTip = @"Restore the value when this window opened.";
        [reset setAccessibilityIdentifier:resetKey];
        [reset setAccessibilityLabel:[@"Reset " stringByAppendingString:title]];
        [reset.cell setAccessibilityLabel:[@"Reset " stringByAppendingString:title]];
        slider.resetButton = reset;
        slider.warning = [NSTextField labelWithString:@"Check the value or reset it. The last accepted value is still in use."];
        slider.warning.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        [slider refresh];
        if (slider.enabled) {
            __weak NSTextField* weakField = field;
            __weak NSButton* weakReset = reset;
            [shortcuts add:entryKey action:@"Focus" perform:^BOOL {
                NSTextField* entry = weakField;
                if (!entry.enabled || ![window makeFirstResponder:entry]) return NO;
                [entry scrollRectToVisible:entry.bounds];
                return YES;
            }];
            [shortcuts add:resetKey action:@"Activate" perform:^BOOL {
                NSButton* button = weakReset;
                if (!button.enabled) return NO;
                [button performClick:nil];
                return YES;
            }];
        }
        NSStackView* row = [NSStackView stackViewWithViews:@[name, slider, field, reset]];
        row.spacing = 8;
        [name.widthAnchor constraintEqualToConstant:170].active = YES;
        [slider.widthAnchor constraintGreaterThanOrEqualToConstant:112].active = YES;
        [slider setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [field.widthAnchor constraintEqualToConstant:114].active = YES;
        [list addArrangedSubview:row];
        [row.widthAnchor constraintEqualToAnchor:list.widthAnchor constant:-32].active = YES;
        [list addArrangedSubview:slider.warning];
        slider.list = list;
    }
    if (list.arrangedSubviews.count == 0) [list addArrangedSubview:[NSTextField labelWithString:@"This plug-in publishes no parameters."]];
    NSSize fit = list.fittingSize;
    [list setFrame:NSMakeRect(0, 0, std::max(scroll.contentView.bounds.size.width, fit.width), fit.height)];
    scroll.documentView = list;
    [window.contentView addSubview:scroll];
    [list scrollRectToVisible:NSMakeRect(0, 0, 1, 1)];
}

inline void edit(Instance& plugin, bool useVendor, NSURL* settings, bool saveOnClose = true) {
    require(plugin.controller.get(), "This VST3 effect has no edit controller.");
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSMenu* bar = [[NSMenu alloc] init];
    NSMenuItem* appItem = [[NSMenuItem alloc] init];
    [bar addItem:appItem]; appItem.submenu = [[NSMenu alloc] init];
    [appItem.submenu addItemWithTitle:@"Close Editor" action:@selector(performClose:) keyEquivalent:@""];
    if (!useVendor) {
        // A helper process has no document application's Edit menu.
        // Give its text fields the usual responder-chain editing actions.
        NSMenuItem* editing = [[NSMenuItem alloc] init];
        [bar addItem:editing];
        editing.submenu = [[NSMenu alloc] initWithTitle:@"Edit"];
        [editing.submenu addItemWithTitle:@"Undo" action:NSSelectorFromString(@"undo:") keyEquivalent:@"z"];
        [editing.submenu addItemWithTitle:@"Redo" action:NSSelectorFromString(@"redo:") keyEquivalent:@"Z"];
        [editing.submenu addItem:NSMenuItem.separatorItem];
        [editing.submenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
        [editing.submenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
        [editing.submenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
        [editing.submenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    }
    NSApp.mainMenu = bar;
    NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 560, 380)
                                                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                    backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.title = plugin.settings[@"descriptor"][@"name"] ?: @"VST3 Effect";
    AUHostPanelDelegate* delegate = [[AUHostPanelDelegate alloc] init];
    delegate->plugin = &plugin;
    window.delegate = delegate;
    auto hostFrame = IPtr<Frame>::adopt(new Frame(window));
    IPtr<IPlugView> view;
    AUHostShortcuts* shortcuts = [[AUHostShortcuts alloc] initWithWindow:window settings:settings vendor:useVendor];
    if (useVendor) {
        view = IPtr<IPlugView>::adopt(plugin.controller->createView(ViewType::kEditor));
        require(view && view->isPlatformTypeSupported(kPlatformTypeNSView) == kResultOk,
                "This VST3 effect provides no native editor. Open its parameter controls.");
        view->setFrame(hostFrame.get());
        ViewRect size{};
        if (view->getSize(&size) == kResultOk && size.getWidth() > 0 && size.getHeight() > 0)
            [window setContentSize:NSMakeSize(size.getWidth(), size.getHeight())];
        require(view->attached((__bridge void*)window.contentView, kPlatformTypeNSView) == kResultOk,
                "The VST3 editor could not attach to its window.");
        delegate->vendor = view.get();
        [AUPluginDisplayReader installInWindow:window];
    } else {
        window.styleMask |= NSWindowStyleMaskResizable;
        window.contentMinSize = NSMakeSize(560, 180);
        addParameters(window, plugin, shortcuts);
    }
    [window center];
    [window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [shortcuts start];
    [NSApp runModalForWindow:window];
    [shortcuts stop];
    if (view) {
        delegate->vendor = nullptr;
        view->removed();
        view->setFrame(nullptr);
    }
    window.delegate = nil;
    if (saveOnClose) plugin.save(settings);
}
}
