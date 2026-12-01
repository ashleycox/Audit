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
@property(nonatomic, strong) NSMutableDictionary<NSNumber*, NSTextField*>* valueLabels;
- (void)adjust:(NSSlider*)sender;
@end

@implementation AUHostPanelDelegate
- (void)windowWillClose:(NSNotification*)notification { [NSApp stopModal]; }
- (void)windowDidBecomeKey:(NSNotification*)notification { if (vendor) vendor->onFocus(true); }
- (void)windowDidResignKey:(NSNotification*)notification { if (vendor) vendor->onFocus(false); }

- (void)adjust:(NSSlider*)sender {
    auto param = static_cast<Steinberg::Vst::ParamID>(sender.tag);
    auto value = sender.doubleValue;
    if (plugin->controller->setParamNormalized(param, value) != Steinberg::kResultOk) return;
    plugin->handler->performEdit(param, value);
    Steinberg::Vst::String128 words{};
    NSString* formatted = nil;
    if (plugin->controller->getParamStringByValue(param, value, words) == Steinberg::kResultOk)
        formatted = AuditHost::text(words);
    formatted = formatted ?: [NSNumberFormatter localizedStringFromNumber:@(value) numberStyle:NSNumberFormatterDecimalStyle];
    self.valueLabels[@(param)].stringValue = formatted;
    [sender setAccessibilityValueDescription:formatted];
}
@end

namespace AuditHost {
inline void addParameters(NSWindow* window, Instance& plugin, AUHostPanelDelegate* delegate, AUHostShortcuts* shortcuts) {
    NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:window.contentView.bounds];
    scroll.hasVerticalScroller = YES;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NSStackView* list = [NSStackView stackViewWithViews:@[]];
    list.orientation = NSUserInterfaceLayoutOrientationVertical;
    list.alignment = NSLayoutAttributeLeading;
    list.spacing = 10;
    list.edgeInsets = NSEdgeInsetsMake(16, 16, 16, 16);
    delegate.valueLabels = [NSMutableDictionary dictionary];
    auto count = plugin.controller->getParameterCount();
    for (int32 i = 0; i < count; ++i) {
        ParameterInfo info{};
        // Skip hidden parameters in the generic editor. Visible rows keep the parameter IDs
        // supplied by the controller.
        if (plugin.controller->getParameterInfo(i, info) != kResultOk || (info.flags & ParameterInfo::kIsHidden)) continue;
        NSString* title = text(info.title);
        NSTextField* name = [NSTextField labelWithString:title];
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        const auto value = plugin.controller->getParamNormalized(info.id);
        NSSlider* slider = [NSSlider sliderWithValue:value minValue:0 maxValue:1 target:delegate action:@selector(adjust:)];
        slider.enabled = !(info.flags & ParameterInfo::kIsReadOnly);
        slider.continuous = YES;
        if (info.stepCount > 0 && info.stepCount <= 128) {
            slider.numberOfTickMarks = info.stepCount + 1;
            slider.allowsTickMarkValuesOnly = YES;
        }
        slider.tag = info.id;
        NSString* key = [NSString stringWithFormat:@"%@ [%u]", title, info.id];
        [slider setAccessibilityIdentifier:key];
        if (slider.enabled) {
            __weak NSSlider* target = slider;
            const double increment = info.stepCount > 0 ? 1.0 / info.stepCount : 0.01;
            for (NSNumber* sign in @[@(-1), @1]) {
                [shortcuts add:key action:sign.intValue > 0 ? @"Increase" : @"Decrease" perform:^BOOL {
                    NSSlider* knob = target;
                    if (!knob || !knob.enabled) return NO;
                    knob.doubleValue = std::clamp(knob.doubleValue + sign.intValue * increment, 0.0, 1.0);
                    return [knob sendAction:knob.action to:knob.target];
                }];
            }
            [shortcuts add:key action:@"Focus" perform:^BOOL {
                NSSlider* knob = target;
                if (!knob || ![window makeFirstResponder:knob]) return NO;
                [knob scrollRectToVisible:knob.bounds];
                return YES;
            }];
        }
        [slider setAccessibilityLabel:title];
        String128 words{};
        auto displayed = plugin.controller->getParamStringByValue(info.id, value, words) == kResultOk ?
            text(words) : [NSNumberFormatter localizedStringFromNumber:@(value) numberStyle:NSNumberFormatterDecimalStyle];
        NSTextField* current = [NSTextField labelWithString:displayed];
        [slider setAccessibilityValueDescription:displayed];
        delegate.valueLabels[@(info.id)] = current;
        NSStackView* row = [NSStackView stackViewWithViews:@[name, slider, current]];
        [name.widthAnchor constraintEqualToConstant:170].active = YES;
        [slider.widthAnchor constraintEqualToConstant:180].active = YES;
        [list addArrangedSubview:row];
    }
    if (list.arrangedSubviews.count == 0) [list addArrangedSubview:[NSTextField labelWithString:@"This plug-in publishes no parameters."]];
    NSSize fit = list.fittingSize;
    [list setFrame:NSMakeRect(0, 0, std::max(CGFloat(480), fit.width), fit.height)];
    scroll.documentView = list;
    [window.contentView addSubview:scroll];
    [list scrollRectToVisible:NSMakeRect(0, NSMaxY(list.bounds)-1, 1, 1)];
}

inline void edit(Instance& plugin, bool useVendor, NSURL* settings, bool saveOnClose = true) {
    require(plugin.controller.get(), "This VST3 effect has no edit controller.");
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSMenu* bar = [[NSMenu alloc] init];
    NSMenuItem* appItem = [[NSMenuItem alloc] init];
    [bar addItem:appItem]; appItem.submenu = [[NSMenu alloc] init];
    [appItem.submenu addItemWithTitle:@"Close Editor" action:@selector(performClose:) keyEquivalent:@""];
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
        addParameters(window, plugin, delegate, shortcuts);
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
