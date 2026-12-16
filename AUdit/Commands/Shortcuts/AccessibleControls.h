#import <AppKit/AppKit.h>

// Hosted views may implement either AppKit accessibility interface. Query only
// public selectors and attributes the object actually supplies.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
NS_INLINE id _Nullable AUditAttribute(id _Nonnull object, NSString * _Nonnull attribute) {
    return [object respondsToSelector:@selector(accessibilityAttributeValue:)] ? [object accessibilityAttributeValue:attribute] : nil;
}
NS_INLINE NSArray * _Nonnull AUditControlChildren(id _Nonnull object) {
    // Prefer the modern children property. Hosted controls sometimes expose the same tree
    // through a legacy attribute or the navigation-order selector.
    NSArray *children = [object respondsToSelector:@selector(accessibilityChildren)] ? [object accessibilityChildren] : nil;
    if (![children isKindOfClass:NSArray.class] || !children.count) children = AUditAttribute(object, NSAccessibilityChildrenAttribute);
    if ((![children isKindOfClass:NSArray.class] || !children.count) && [object respondsToSelector:@selector(accessibilityChildrenInNavigationOrder)]) {
        children = [object accessibilityChildrenInNavigationOrder];
    }
    return [children isKindOfClass:NSArray.class] ? children : @[];
}
NS_INLINE NSString * _Nonnull AUditControlString(id _Nonnull object, NSString * _Nonnull attribute) {
    id value = nil;
    if ([attribute isEqual:NSAccessibilityRoleAttribute] && [object respondsToSelector:@selector(accessibilityRole)]) value = [object accessibilityRole];
    if ([attribute isEqual:NSAccessibilitySubroleAttribute] && [object respondsToSelector:@selector(accessibilitySubrole)]) value = [object accessibilitySubrole];
    if ([attribute isEqual:NSAccessibilityIdentifierAttribute] && [object respondsToSelector:@selector(accessibilityIdentifier)]) value = [object accessibilityIdentifier];
    if ([attribute isEqual:NSAccessibilityTitleAttribute] && [object respondsToSelector:@selector(accessibilityTitle)]) value = [object accessibilityTitle];
    if ([attribute isEqual:NSAccessibilityDescriptionAttribute] && [object respondsToSelector:@selector(accessibilityLabel)]) value = [object accessibilityLabel];
    if ([attribute isEqual:NSAccessibilityPlaceholderValueAttribute] && [object respondsToSelector:@selector(accessibilityPlaceholderValue)]) value = [object accessibilityPlaceholderValue];
    if ([attribute isEqual:NSAccessibilityHelpAttribute] && [object respondsToSelector:@selector(accessibilityHelp)]) value = [object accessibilityHelp];
    if (![value isKindOfClass:NSString.class] || ![value length]) value = AUditAttribute(object, attribute);
    return [value isKindOfClass:NSString.class] ? value : @"";
}
// SwiftUI menu buttons can return an attributed title even through a selector
// declared to return NSString. Check the object before bridging it to Swift.
// The older plain-string lookup above remains the source of preset identifiers.
NS_INLINE NSString * _Nonnull AUditControlTitle(id _Nonnull object) {
    id value = [object respondsToSelector:@selector(accessibilityTitle)] ? [object accessibilityTitle] : nil;
    if (!value) value = AUditAttribute(object, NSAccessibilityTitleAttribute);
    if ([value isKindOfClass:NSAttributedString.class]) return [(NSAttributedString *)value string];
    return [value isKindOfClass:NSString.class] ? value : @"";
}
NS_INLINE id _Nullable AUditHelpHitTest(NSView * _Nonnull view, NSPoint screenPoint) {
    return [view accessibilityHitTest:screenPoint];
}
NS_INLINE BOOL AUditControlEnabled(id _Nonnull object) {
    if ([object respondsToSelector:@selector(isAccessibilityEnabled)]) return [object isAccessibilityEnabled];
    NSNumber *value = AUditAttribute(object, NSAccessibilityEnabledAttribute);
    return ![value isKindOfClass:NSNumber.class] || value.boolValue;
}
NS_INLINE NSRect AUditControlFrame(id _Nonnull object) {
    if ([object respondsToSelector:@selector(accessibilityFrame)]) return [object accessibilityFrame];
    NSValue *position = AUditAttribute(object, NSAccessibilityPositionAttribute);
    NSValue *size = AUditAttribute(object, NSAccessibilitySizeAttribute);
    if (![position isKindOfClass:NSValue.class] || ![size isKindOfClass:NSValue.class] ||
        strcmp(position.objCType, @encode(NSPoint)) || strcmp(size.objCType, @encode(NSSize))) return NSZeroRect;
    return (NSRect){ position.pointValue, size.sizeValue };
}
#pragma clang diagnostic pop

NS_INLINE BOOL AUditInvokeCustomAction(NSAccessibilityCustomAction * _Nonnull action) {
    if (action.handler) return action.handler();
    id target = action.target;
    SEL selector = action.selector;
    if (!target || !selector || ![target respondsToSelector:selector]) return NO;
    // The custom action can use a closure or an Objective-C selector. Check the selector's
    // argument count and return type before invoking it.
    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    if ((signature.numberOfArguments != 2 && signature.numberOfArguments != 3) ||
        strcmp(signature.methodReturnType, @encode(BOOL)) != 0) return NO;
    if (signature.numberOfArguments == 3 && [signature getArgumentTypeAtIndex:2][0] != '@') return NO;
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    invocation.target = target;
    invocation.selector = selector;
    if (signature.numberOfArguments == 3) [invocation setArgument:&action atIndex:2];
    [invocation invoke];
    BOOL result;
    [invocation getReturnValue:&result];
    return result;
}

// AppKit's public action list also describes custom and vendor accessibility roles.
NS_INLINE NSArray<NSString *> * _Nonnull AUditAccessibilityActions(id _Nonnull value) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if ([value respondsToSelector:@selector(accessibilityActionNames)]) return [value accessibilityActionNames] ?: @[];
#pragma clang diagnostic pop
    return @[];
}

NS_INLINE BOOL AUditPerformAccessibilityAction(id _Nonnull value, NSString * _Nonnull action) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (![value respondsToSelector:@selector(accessibilityPerformAction:)] || ![AUditAccessibilityActions(value) containsObject:action]) return NO;
    [value accessibilityPerformAction:action];
    return YES;
#pragma clang diagnostic pop
}

NS_INLINE NSArray<NSAccessibilityCustomAction *> * _Nonnull AUditControlCustomActions(id _Nonnull element) {
    return [element respondsToSelector:@selector(accessibilityCustomActions)] ? ([element accessibilityCustomActions] ?: @[]) : @[];
}

NS_INLINE BOOL AUditFocusControl(id _Nonnull element) {
    if ([element respondsToSelector:@selector(setAccessibilityFocused:)]) {
        [element setAccessibilityFocused:YES];
        if ([element respondsToSelector:@selector(isAccessibilityFocused)] && [element isAccessibilityFocused]) return YES;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (![element respondsToSelector:@selector(accessibilityIsAttributeSettable:)] ||
        ![element accessibilityIsAttributeSettable:NSAccessibilityFocusedAttribute] ||
        ![element respondsToSelector:@selector(accessibilitySetValue:forAttribute:)]) return NO;
    [element accessibilitySetValue:@YES forAttribute:NSAccessibilityFocusedAttribute];
    return [AUditAttribute(element, NSAccessibilityFocusedAttribute) isEqual:@YES];
#pragma clang diagnostic pop
}

NS_INLINE BOOL AUditActivateControl(id _Nonnull element, SEL _Nonnull selector) {
    if (![element respondsToSelector:selector]) {
        if (selector == @selector(accessibilityPerformPress)) return AUditPerformAccessibilityAction(element, NSAccessibilityPressAction);
        if (selector == @selector(accessibilityPerformIncrement)) return AUditPerformAccessibilityAction(element, NSAccessibilityIncrementAction);
        if (selector == @selector(accessibilityPerformDecrement)) return AUditPerformAccessibilityAction(element, NSAccessibilityDecrementAction);
        return NO;
    }
    if (selector == @selector(accessibilityPerformPress)) return [element accessibilityPerformPress];
    if (selector == @selector(accessibilityPerformIncrement)) return [element accessibilityPerformIncrement];
    if (selector == @selector(accessibilityPerformDecrement)) return [element accessibilityPerformDecrement];
    return NO;
}
