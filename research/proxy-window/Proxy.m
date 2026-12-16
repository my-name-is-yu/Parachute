#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import "Video.h"
#import "Workspace.h"

static id Read(AXUIElementRef element, NSString *name) {
    CFTypeRef result = NULL;
    if (!element || AXUIElementCopyAttributeValue(element, (__bridge CFStringRef)name, &result) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(result);
}

static NSArray *Children(AXUIElementRef element) {
    CFArrayRef result = NULL;
    CFIndex count = 0;
    AXError status = AXUIElementGetAttributeValueCount(element, CFSTR("AXChildren"), &count);
    if (status == kAXErrorAttributeUnsupported || status == kAXErrorNoValue || (status == kAXErrorSuccess && !count)) return @[];
    if (status != kAXErrorSuccess) return nil;
    if (count > 512 || AXUIElementCopyAttributeValues(element, CFSTR("AXChildren"), 0, count, &result) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(result);
}

static NSRect Bounds(AXUIElementRef element) {
    id p = Read(element, @"AXPosition"), s = Read(element, @"AXSize");
    CGPoint origin;
    CGSize size;
    if (!p || !s || CFGetTypeID((__bridge CFTypeRef)p) != AXValueGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)s) != AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)p, kAXValueCGPointType, &origin) ||
        !AXValueGetValue((__bridge AXValueRef)s, kAXValueCGSizeType, &size)) return NSZeroRect;
    return (NSRect){origin, size};
}

static void Log(NSString *kind, NSDictionary *metadata) {
    NSMutableDictionary *row = [metadata mutableCopy];
    row[@"kind"] = kind;
    row[@"t"] = @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
    if (WorkspaceIsRunning()) {
        WorkspaceRecord(row);
        return;
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:row options:0 error:NULL];
    if (json) {
        fwrite(json.bytes, 1, json.length, stdout);
        putchar('\n');
        fflush(stdout);
    }
}

static NSDictionary *Window(CGWindowID wid) {
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, wid));
    return rows.firstObject;
}

static NSRect WindowBounds(NSDictionary *row) {
    CGRect frame = CGRectZero;
    NSDictionary *value = row[(__bridge NSString *)kCGWindowBounds];
    if (value) CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)value, &frame);
    return frame;
}

@class Mirror, Surface;
@interface Node : NSAccessibilityElement
@property(nonatomic, weak) Mirror *mirror;
@property(nonatomic, weak) id parent;
@property(nonatomic, strong) id origin;
@property(nonatomic, copy) NSArray<Node *> *cached;
@property(nonatomic) NSTimeInterval checked;
@property(nonatomic) NSUInteger depth;
@property(nonatomic) BOOL detached;
@property(nonatomic) BOOL observing;
- (NSArray<Node *> *)branch:(BOOL)force;
- (NSArray<NSString *> *)actions;
- (BOOL)relay:(NSString *)name value:(id)value;
- (BOOL)relay:(NSString *)name value:(id)value path:(NSString *)path;
- (void)invalidate;
@end

@interface Mirror : NSObject
@property(nonatomic) CGWindowID wid;
@property(nonatomic) pid_t pid;
@property(nonatomic, strong) id app;
@property(nonatomic, strong) id origin;
@property(nonatomic, strong) Node *root;
@property(nonatomic, weak) Surface *surface;
@property(nonatomic) AXObserverRef observer;
@property(nonatomic) BOOL stopped;
@property(nonatomic) NSUInteger nodes;
@property(nonatomic) BOOL metrics;
- (void)watch:(AXUIElementRef)element;
- (void)unwatch:(AXUIElementRef)element;
- (BOOL)valid;
- (NSRect)map:(NSRect)frame inWindow:(NSRect)source;
- (Node *)hit:(NSPoint)point;
- (Node *)hit:(NSPoint)point operation:(NSString *)operation;
@end

@interface Surface : NSView
@property(nonatomic, strong) Mirror *mirror;
@property(nonatomic) BOOL firstMouse;
@property(nonatomic) BOOL testInput;
@property(nonatomic) BOOL clickDown;
@property(nonatomic) NSPoint clickPoint;
@property(nonatomic) BOOL interactive;
@property(nonatomic, weak) Node *keyTarget;
@end

static AXUIElementRef Ref(id object) { return (__bridge AXUIElementRef)object; }

static void Change(AXObserverRef observer, AXUIElementRef element, CFStringRef notification, void *context) {
    Mirror *mirror = (__bridge Mirror *)context;
    if (mirror.stopped) return;
    if (CFEqual(notification, kAXUIElementDestroyedNotification) && CFEqual(element, Ref(mirror.origin))) {
        mirror.stopped = YES;
        Log(@"origin-destroyed", @{});
        [mirror.surface.window orderOut:nil];
        return;
    }
    NSMutableArray<Node *> *pending = [NSMutableArray arrayWithObject:mirror.root];
    while (pending.count) {
        Node *node = pending.lastObject;
        [pending removeLastObject];
        if (CFEqual(element, Ref(node.origin))) {
            node.checked = 0;
            if (CFEqual(notification, kAXUIElementDestroyedNotification) && [node.parent isKindOfClass:Node.class])
                [(Node *)node.parent setChecked:0];
            if ([(__bridge NSString *)notification isEqualToString:@"AXValueChanged"])
                NSAccessibilityPostNotification(node, NSAccessibilityValueChangedNotification);
            Log(@"observer", @{@"depth": @(node.depth), @"notification": (__bridge NSString *)notification});
            break;
        }
        [pending addObjectsFromArray:node.cached ?: @[]];
    }
}

@implementation Mirror
static NSArray<NSString *> *Notifications(void) {
    return @[@"AXUIElementDestroyed", @"AXLayoutChanged", @"AXChildrenChanged", @"AXValueChanged", @"AXMoved", @"AXResized"];
}
- (void)watch:(AXUIElementRef)element {
    if (!_observer) return;
    for (NSString *name in Notifications()) {
        AXObserverAddNotification(_observer, element, (__bridge CFStringRef)name, (__bridge void *)self);
    }
}
- (void)unwatch:(AXUIElementRef)element {
    if (!_observer) return;
    for (NSString *name in Notifications())
        AXObserverRemoveNotification(_observer, element, (__bridge CFStringRef)name);
}
- (BOOL)valid {
    NSDictionary *row = Window(_wid);
    return !_stopped && [row[(__bridge NSString *)kCGWindowOwnerPID] intValue] == _pid &&
        NSEqualRects(WindowBounds(row), Bounds(Ref(_origin))) && !NSIsEmptyRect(WindowBounds(row));
}
- (NSRect)map:(NSRect)frame inWindow:(NSRect)source {
    if (NSIsEmptyRect(source) || NSIsEmptyRect(frame)) return NSZeroRect;
    NSRect screen = [_surface.window convertRectToScreen:[_surface convertRect:_surface.bounds toView:nil]];
    CGFloat sx = NSWidth(screen) / NSWidth(source), sy = NSHeight(screen) / NSHeight(source);
    return NSMakeRect(NSMinX(screen) + (NSMinX(frame) - NSMinX(source)) * sx,
                      NSMaxY(screen) - (NSMaxY(frame) - NSMinY(source)) * sy, NSWidth(frame) * sx, NSHeight(frame) * sy);
}
- (Node *)hit:(NSPoint)point {
    return [self hit:point operation:@"AXPress"];
}
- (Node *)hit:(NSPoint)point operation:(NSString *)operation {
    if (![self valid]) return nil;
    NSRect source = Bounds(Ref(_origin)), mapped = [self map:source inWindow:source];
    if (!NSPointInRect(point, mapped)) return nil;
    NSMutableArray *pending = [NSMutableArray arrayWithObject:@[_root, [NSValue valueWithRect:mapped]]];
    NSMutableArray<Node *> *hits = [NSMutableArray array];
    NSUInteger count = 0;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.65;
    while (pending.count) {
        if (++count > 384 || NSProcessInfo.processInfo.systemUptime > deadline) return nil;
        NSArray *entry = pending.lastObject;
        [pending removeLastObject];
        Node *node = entry[0];
        NSRect clip = [entry[1] rectValue];
        NSRect frame = [self map:Bounds(Ref(node.origin)) inWindow:source];
        NSString *role = node.accessibilityRole;
        if ([role isEqualToString:@"AXScrollArea"] || [role isEqualToString:@"AXWebArea"])
            clip = NSIntersectionRect(clip, frame);
        if (!NSPointInRect(point, clip)) continue;
        if (NSPointInRect(point, frame) && node.accessibilityEnabled && [node.actions containsObject:operation])
            [hits addObject:node];
        NSArray *children = [node branch:YES];
        if (!children) return nil;
        for (Node *child in children) [pending addObject:@[child, [NSValue valueWithRect:clip]]];
    }
    Node *winner = nil;
    for (Node *candidate in hits) {
        BOOL ancestor = NO;
        for (Node *other in hits) {
            for (id p = other.parent; [p isKindOfClass:Node.class]; p = [(Node *)p parent])
                if (p == candidate) ancestor = YES;
        }
        if (!ancestor && winner) return nil;
        if (!ancestor) winner = candidate;
    }
    Log(@"hit", @{@"visited": @(count), @"resolved": @(winner != nil)});
    return winner;
}
@end

static NSDictionary<NSString *, NSString *> *Selectors(void) {
    return @{@"accessibilityPerformPress": @"AXPress", @"accessibilityPerformIncrement": @"AXIncrement",
             @"accessibilityPerformDecrement": @"AXDecrement", @"accessibilityPerformConfirm": @"AXConfirm",
             @"accessibilityPerformShowMenu": @"AXShowMenu", @"setAccessibilityValue:": @"AXValue",
             @"setAccessibilitySelectedText:": @"AXSelectedText", @"setAccessibilitySelectedTextRange:": @"AXSelectedTextRange"};
}

@implementation Node
- (NSArray<Node *> *)branch:(BOOL)force {
    if (_detached || _mirror.stopped) return nil;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!force && _cached && now - _checked < 0.35) return _cached;
    NSArray *children = Children(Ref(_origin));
    if (!children || (children.count && _depth >= 24)) return nil;
    NSMapTable *old = [NSMapTable strongToStrongObjectsMapTable];
    for (Node *child in _cached) [old setObject:child forKey:child.origin];
    NSMutableArray *next = [NSMutableArray array];
    NSUInteger added = 0;
    for (id raw in children) {
        if (CFGetTypeID((__bridge CFTypeRef)raw) != AXUIElementGetTypeID()) continue;
        Node *child = [old objectForKey:raw];
        if (child) [old removeObjectForKey:raw];
        else {
            if (_mirror.nodes + ++added > 4096) return nil;
            for (id n = self; [n isKindOfClass:Node.class]; n = [(Node *)n parent])
                if (CFEqual((__bridge CFTypeRef)raw, Ref([(Node *)n origin]))) return nil;
            child = [Node new];
            child.mirror = _mirror;
            child.origin = raw;
            child.parent = self;
            child.depth = _depth + 1;
        }
        [next addObject:child];
    }
    for (Node *child in old.objectEnumerator) [child invalidate];
    BOOL changed = _cached && ![_cached isEqualToArray:next];
    _cached = next;
    _mirror.nodes += added;
    if (!_observing) {
        [_mirror watch:Ref(_origin)];
        _observing = YES;
    }
    _checked = now;
    if (changed || _mirror.metrics)
        Log(changed ? @"branch-diff" : @"branch-refresh",
            @{@"depth": @(_depth), @"children": @(next.count), @"origin": @(_mirror.wid),
              @"elapsedMs": @((NSProcessInfo.processInfo.systemUptime - now) * 1000)});
    return _cached;
}
- (void)invalidate {
    if (_detached) return;
    _detached = YES;
    if (_observing) [_mirror unwatch:Ref(_origin)];
    for (Node *node in _cached) [node invalidate];
    _cached = nil;
    _mirror.nodes--;
}
- (NSArray *)accessibilityChildren { return [self branch:NO]; }
- (id)accessibilityParent { return _parent; }
- (id)accessibilityWindow { return _mirror.surface.window; }
- (id)accessibilityTopLevelUIElement { return _mirror.surface.window; }
- (BOOL)isAccessibilityElement { return !_detached; }
- (NSString *)accessibilityRole { return _depth ? Read(Ref(_origin), @"AXRole") ?: @"AXGroup" : @"AXGroup"; }
- (NSString *)accessibilitySubrole { return _depth ? Read(Ref(_origin), @"AXSubrole") : nil; }
- (NSString *)accessibilityTitle { return _depth ? Read(Ref(_origin), @"AXTitle") : @"Mirrored window"; }
- (NSString *)accessibilityLabel { return Read(Ref(_origin), @"AXDescription"); }
- (BOOL)secure { return [self.accessibilitySubrole isEqualToString:@"AXSecureTextField"]; }
- (id)accessibilityValue {
    if ([self secure]) return nil;
    id value = Read(Ref(_origin), @"AXValue");
    return [value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class] ? value : nil;
}
- (NSString *)accessibilitySelectedText { return [self secure] ? nil : Read(Ref(_origin), @"AXSelectedText"); }
- (NSRange)accessibilitySelectedTextRange {
    id value = [self secure] ? nil : Read(Ref(_origin), @"AXSelectedTextRange");
    CFRange range;
    if (value && CFGetTypeID((__bridge CFTypeRef)value) == AXValueGetTypeID() &&
        AXValueGetValue((__bridge AXValueRef)value, kAXValueCFRangeType, &range) && range.location >= 0 && range.length >= 0)
        return NSMakeRange(range.location, range.length);
    return NSMakeRange(NSNotFound, 0);
}
- (NSRect)accessibilityFrame { return [_mirror map:Bounds(Ref(_origin)) inWindow:Bounds(Ref(_mirror.origin))]; }
- (BOOL)isAccessibilityEnabled { return !_detached && ![Read(Ref(_origin), @"AXEnabled") isEqual:@NO]; }
- (NSArray<NSString *> *)actions {
    CFArrayRef names = NULL;
    if (_detached || !_depth || AXUIElementCopyActionNames(Ref(_origin), &names) != kAXErrorSuccess) return @[];
    return CFBridgingRelease(names);
}
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector {
    NSString *operation = Selectors()[NSStringFromSelector(selector)];
    if (!operation) return [super isAccessibilitySelectorAllowed:selector];
    if (!_depth || _detached || [self secure]) return NO;
    if ([NSStringFromSelector(selector) hasPrefix:@"set"]) {
        Boolean allowed = false;
        return AXUIElementIsAttributeSettable(Ref(_origin), (__bridge CFStringRef)operation, &allowed) == kAXErrorSuccess && allowed;
    }
    return [[self actions] containsObject:operation];
}
- (BOOL)relay:(NSString *)name value:(id)value {
    return [self relay:name value:value path:@"ax"];
}
- (BOOL)relay:(NSString *)name value:(id)value path:(NSString *)path {
    Mirror *mirror = _mirror;
    pid_t front = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    id focused = Read(Ref(mirror.app), @"AXFocusedWindow");
    BOOL proxyKey = [path isEqualToString:@"window-key"] && mirror.surface.window.isKeyWindow;
    BOOL allowed = _depth && !_detached && ![self secure] && self.accessibilityEnabled && [mirror valid] &&
        (proxyKey || front != getpid()) && (front != mirror.pid || (focused && ![focused isEqual:mirror.origin]));
    for (Node *node = self; allowed && [node.parent isKindOfClass:Node.class]; node = node.parent)
        allowed = [[(Node *)node.parent branch:YES] containsObject:node];
    AXError status = kAXErrorCannotComplete;
    if (allowed && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == front &&
        (front != mirror.pid || [Read(Ref(mirror.app), @"AXFocusedWindow") isEqual:focused])) {
        if (value) {
            Boolean writable = false;
            if (AXUIElementIsAttributeSettable(Ref(_origin), (__bridge CFStringRef)name, &writable) == kAXErrorSuccess && writable)
                status = AXUIElementSetAttributeValue(Ref(_origin), (__bridge CFStringRef)name, (__bridge CFTypeRef)value);
        } else if ([[self actions] containsObject:name]) {
            status = AXUIElementPerformAction(Ref(_origin), (__bridge CFStringRef)name);
        }
    }
    BOOL focusChanged = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != front ||
        (front == mirror.pid && ![Read(Ref(mirror.app), @"AXFocusedWindow") isEqual:focused]);
    Log(@"relay", @{@"operation": name, @"status": @(status), @"depth": @(_depth), @"focusChanged": @(focusChanged),
                     @"path": path, @"origin": @(mirror.wid)});
    if (focusChanged) mirror.stopped = YES;
    return status == kAXErrorSuccess && !focusChanged;
}
- (BOOL)accessibilityPerformPress { return [self relay:@"AXPress" value:nil]; }
- (BOOL)accessibilityPerformIncrement { return [self relay:@"AXIncrement" value:nil]; }
- (BOOL)accessibilityPerformDecrement { return [self relay:@"AXDecrement" value:nil]; }
- (BOOL)accessibilityPerformConfirm { return [self relay:@"AXConfirm" value:nil]; }
- (BOOL)accessibilityPerformShowMenu { return [self relay:@"AXShowMenu" value:nil]; }
- (void)setAccessibilityValue:(id)value {
    if ([value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class]) [self relay:@"AXValue" value:value];
}
- (void)setAccessibilitySelectedText:(NSString *)text { if (text) [self relay:@"AXSelectedText" value:text]; }
- (void)setAccessibilitySelectedTextRange:(NSRange)range {
    if (range.location > LONG_MAX || range.length > LONG_MAX - range.location) return;
    CFRange converted = CFRangeMake(range.location, range.length);
    id value = CFBridgingRelease(AXValueCreate(kAXValueCFRangeType, &converted));
    if (value) [self relay:@"AXSelectedTextRange" value:value];
}
@end

@implementation Surface
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return _firstMouse; }
- (BOOL)acceptsFirstResponder { return _testInput; }
- (void)receipt:(NSEvent *)event {
    if (!_testInput) return;
    Log(@"surface-input", @{@"type": @(event.type), @"clickCount": @(event.type == NSEventTypeLeftMouseDown ? event.clickCount : 0)});
}
- (void)mouseDown:(NSEvent *)event {
    [self receipt:event];
    _clickDown = _testInput && event.clickCount == 1;
    _clickPoint = event.locationInWindow;
}
- (void)mouseUp:(NSEvent *)event {
    [self receipt:event];
    BOOL click = _clickDown && event.clickCount == 1 &&
        hypot(_clickPoint.x - event.locationInWindow.x, _clickPoint.y - event.locationInWindow.y) < 2;
    _clickDown = NO;
    if (click) {
        NSPoint screen = [self.window convertPointToScreen:event.locationInWindow];
        Node *target = [_mirror hit:screen];
        _keyTarget = target;
        if (_interactive) Log(@"input-path", @{@"path": @"window-click", @"resolved": @(target != nil)});
        if (target) [target relay:@"AXPress" value:nil path:@"window-click"];
    }
}
- (void)rightMouseDown:(NSEvent *)event { [self receipt:event]; }
- (void)rightMouseUp:(NSEvent *)event { [self receipt:event]; }
- (void)mouseDragged:(NSEvent *)event { _clickDown = NO; [self receipt:event]; }
- (void)mouseMoved:(NSEvent *)event { [self receipt:event]; }
- (void)scrollWheel:(NSEvent *)event {
    [self receipt:event];
    if (!_interactive || !event.scrollingDeltaY || event.momentumPhase != NSEventPhaseNone) return;
    NSString *operation = event.scrollingDeltaY < 0 ? @"AXScrollDownByPage" : @"AXScrollUpByPage";
    NSPoint point = [self.window convertPointToScreen:event.locationInWindow];
    Node *target = [_mirror hit:point operation:operation];
    Log(@"input-path", @{@"path": @"window-scroll", @"resolved": @(target != nil)});
    if (target) [target relay:operation value:nil path:@"window-scroll"];
}
- (void)keyDown:(NSEvent *)event {
    [self receipt:event];
    if (!_interactive) return;
    BOOL bare = !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift));
    BOOL activation = event.keyCode == kVK_Return || event.keyCode == kVK_Space || event.keyCode == kVK_ANSI_KeypadEnter;
    Node *target = self.window.isKeyWindow && bare && !event.ARepeat && activation ? _keyTarget : nil;
    Log(@"input-path", @{@"path": @"window-key", @"resolved": @(target != nil)});
    if (target) [target relay:@"AXPress" value:nil path:@"window-key"];
}
- (void)keyUp:(NSEvent *)event { [self receipt:event]; }
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityRole { return @"AXGroup"; }
- (NSArray *)accessibilityChildren { return _mirror.stopped ? @[] : @[_mirror.root]; }
- (id)accessibilityHitTest:(NSPoint)point { return [_mirror hit:point] ?: self; }
- (void)drawRect:(NSRect)dirtyRect {
    [NSColor.windowBackgroundColor setFill];
    NSRectFill(dirtyRect);
    [@"AX proxy — video not connected" drawAtPoint:NSMakePoint(18, 18)
                                  withAttributes:@{NSForegroundColorAttributeName: NSColor.labelColor}];
}
@end

@interface PassivePanel : NSPanel
@property(nonatomic) BOOL nativeHit;
@property(nonatomic) BOOL keyboardAllowed;
@end
@implementation PassivePanel
- (BOOL)canBecomeKeyWindow { return _keyboardAllowed; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)sendEvent:(NSEvent *)event {
    if ([(Surface *)self.contentView testInput])
        Log(@"window-input", @{@"type": @(event.type), @"keyWindow": @(self.isKeyWindow), @"active": @(NSApp.isActive)});
    [super sendEvent:event];
}
- (id)accessibilityHitTest:(NSPoint)point {
    if (_nativeHit) return [super accessibilityHitTest:point];
    Surface *surface = (Surface *)self.contentView;
    NSRect bounds = [self convertRectToScreen:[surface convertRect:surface.bounds toView:nil]];
    return NSPointInRect(point, bounds) ? [surface accessibilityHitTest:point] : [super accessibilityHitTest:point];
}
@end

@interface ProxyApplication : NSApplication
@property(nonatomic) BOOL inputDiagnostics;
@property(nonatomic, weak) PassivePanel *clickBridge;
@property(nonatomic) NSTimeInterval downTime;
@property(nonatomic) CGPoint downPoint;
@end
@implementation ProxyApplication
- (void)sendEvent:(NSEvent *)event {
    if (_inputDiagnostics && (!WorkspaceIsRunning() || (_clickBridge && event.window == _clickBridge)))
        Log(@"app-input", @{@"type": @(event.type), @"active": @(self.isActive)});
    PassivePanel *panel = _clickBridge;
    if (panel && !panel.isKeyWindow && !self.isActive &&
        (event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeLeftMouseUp)) {
        CGEventRef raw = event.CGEvent;
        BOOL tagged = raw && CGEventGetIntegerValueField(raw, kCGEventSourceUserData) == 0x50415242;
        BOOL target = raw && CGEventGetIntegerValueField(raw, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent) == panel.windowNumber;
        if (!WorkspaceIsRunning() || target || event.window == panel)
            Log(@"app-click-guard", @{@"tagged": @(tagged), @"target": @(target), @"type": @(event.type)});
        if (tagged && target) {
            CGPoint global = CGEventGetLocation(raw);
            CGFloat top = CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID()));
            CGPoint screen = CGPointMake(global.x, top - global.y);
            Surface *surface = (Surface *)panel.contentView;
            NSRect frame = [panel convertRectToScreen:[surface convertRect:surface.bounds toView:nil]];
            if (event.type == NSEventTypeLeftMouseDown) {
                _downTime = NSPointInRect(screen, frame) && event.clickCount == 1 ? event.timestamp : 0;
                _downPoint = global;
            } else {
                BOOL matched = _downTime > 0 && event.timestamp >= _downTime && event.timestamp - _downTime <= 0.5 &&
                    hypot(global.x - _downPoint.x, global.y - _downPoint.y) < 2 && NSPointInRect(screen, frame);
                _downTime = 0;
                Node *node = matched ? [surface.mirror hit:screen] : nil;
                Log(@"app-click", @{@"matched": @(matched), @"resolved": @(node != nil)});
                if (node) [node relay:@"AXPress" value:nil path:@"tagged-pid-click"];
            }
            return;
        }
    }
    [super sendEvent:event];
}
@end

@interface ProxySession : NSObject <WorkspaceProxy>
@property(nonatomic, strong) PassivePanel *panel;
@property(nonatomic, strong) ProxyVideo *video;
@property(nonatomic, strong) Mirror *mirror;
- (void)close;
@end
@implementation ProxySession
- (void)close {
    [_video stop];
    [_panel orderOut:nil];
    _mirror.stopped = YES;
    if (_mirror.observer) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(_mirror.observer), kCFRunLoopCommonModes);
        CFRelease(_mirror.observer);
        _mirror.observer = NULL;
    }
}
@end

static ProxySession *OpenProxy(CGWindowID wid, NSScreen *screen, NSSet *options, Class surfaceClass) {
        Mirror *mirror = [Mirror new];
        mirror.wid = wid;
        mirror.metrics = [options containsObject:@"--metrics"];
        NSDictionary *window = Window(mirror.wid);
        mirror.pid = [window[(__bridge NSString *)kCGWindowOwnerPID] intValue];
        NSRect frame = WindowBounds(window);
        if (mirror.pid <= 1 || NSIsEmptyRect(frame) || ![window[(__bridge NSString *)kCGWindowLayer] isEqual:@0]) return nil;
        mirror.app = CFBridgingRelease(AXUIElementCreateApplication(mirror.pid));
        AXUIElementSetMessagingTimeout(Ref(mirror.app), 0.15);
        for (id item in Read(Ref(mirror.app), @"AXWindows")) {
            if (!NSEqualRects(frame, Bounds(Ref(item)))) continue;
            if (mirror.origin) return nil;
            mirror.origin = item;
        }
        if (!mirror.origin) return nil;
        ProxyApplication *application = (ProxyApplication *)[ProxyApplication sharedApplication];
        application.inputDiagnostics = [options containsObject:@"--test-input"];
        NSRect display = screen.visibleFrame;
        BOOL interactive = [options containsObject:@"--interactive"];
        CGFloat fraction = interactive ? 0.92 : 0.44;
        CGFloat scale = MIN(interactive ? 1.0 : 0.8, MIN(NSWidth(display) * fraction / NSWidth(frame),
            NSHeight(display) * (interactive ? 0.85 : 0.7) / NSHeight(frame)));
        NSRect rect = NSMakeRect(NSMaxX(display) - NSWidth(frame) * scale - 25, NSMinY(display) + 30,
                                 NSWidth(frame) * scale, NSHeight(frame) * scale);
        PassivePanel *panel = [[PassivePanel alloc] initWithContentRect:rect
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        panel.title = @"Parachute AX Proxy";
        panel.hidesOnDeactivate = NO;
        panel.ignoresMouseEvents = [options containsObject:@"--pass-through"];
        panel.nativeHit = [options containsObject:@"--native-hit"];
        panel.keyboardAllowed = [options containsObject:@"--keyboard"];
        Surface *surface = [[surfaceClass alloc] initWithFrame:(NSRect){NSZeroPoint, rect.size}];
        surface.firstMouse = [options containsObject:@"--first-mouse"];
        surface.testInput = [options containsObject:@"--test-input"];
        surface.interactive = interactive;
        panel.acceptsMouseMovedEvents = surface.testInput;
        surface.mirror = mirror;
        mirror.surface = surface;
        mirror.root = [Node new];
        mirror.root.origin = mirror.origin;
        mirror.root.parent = surface;
        mirror.root.mirror = mirror;
        mirror.nodes = 1;
        panel.contentView = surface;
        if ([options containsObject:@"--virtual-panel"]) {
            [panel setFrameOrigin:rect.origin];
            NSRect actual = panel.frame;
            if (!NSContainsRect(screen.frame, actual)) {
                Log(@"virtual-panel-placement", @{@"screen": NSStringFromRect(screen.frame),
                                                   @"panel": NSStringFromRect(actual)});
                return nil;
            }
            for (NSScreen *other in NSScreen.screens)
                if (![other.deviceDescription[@"NSScreenNumber"] isEqual:screen.deviceDescription[@"NSScreenNumber"]] &&
                    NSIntersectsRect(other.frame, actual)) return nil;
        }
        if (surface.testInput) [panel makeFirstResponder:surface];
        if ([options containsObject:@"--app-click"]) application.clickBridge = panel;
        AXObserverRef observer = NULL;
        AXError observation = AXObserverCreate(mirror.pid, Change, &observer);
        if (observer) {
            mirror.observer = observer;
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), kCFRunLoopCommonModes);
            [mirror watch:Ref(mirror.origin)];
            mirror.root.observing = YES;
        }
        if ([options containsObject:@"--virtual-panel"]) [panel orderBack:nil];
        else [panel orderFrontRegardless];
        Log(@"ready", @{@"pid": @(NSProcessInfo.processInfo.processIdentifier), @"wid": @(panel.windowNumber),
                         @"origin": @(mirror.wid), @"observerStatus": @(observation)});
        ProxySession *session = [ProxySession new];
        session.panel = panel;
        session.mirror = mirror;
        if ([options containsObject:@"--video"]) {
            BOOL metrics = mirror.metrics;
            session.video = [[ProxyVideo alloc] initWithView:surface window:wid owner:mirror.pid
                report:^(NSString *kind, NSDictionary *row) {
                    if (metrics || ![kind isEqualToString:@"video-frame"]) {
                        NSMutableDictionary *data = [row mutableCopy];
                        data[@"origin"] = @(wid);
                        Log(kind, data);
                    }
                }];
            session.video.freshnessMetrics = [options containsObject:@"--video-freshness"];
            [session.video start];
        }
        return session;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 1 && [NSBundle.mainBundle.bundlePath.pathExtension isEqual:@"app"]) {
            [ProxyApplication sharedApplication];
            return RunWorkspace(^id<WorkspaceProxy>(CGWindowID wid, NSScreen *screen, BOOL keyboard) {
                NSMutableSet *options = [NSMutableSet setWithArray:@[@"--video", @"--test-input", @"--first-mouse",
                                                                     @"--app-click", @"--interactive"]];
                if (keyboard) [options addObject:@"--keyboard"];
                return OpenProxy(wid, screen, options, Surface.class);
            });
        }
        if (argc < 2 || !AXIsProcessTrusted()) {
            fprintf(stderr, "usage: proxy WINDOW_ID [--video] [--metrics] [--display=ID] [--also=WINDOW_ID] [--pass-through] [--native-hit] [--test-input] [--first-mouse] [--app-click]\n");
            return 2;
        }
        NSMutableSet *options = [NSMutableSet set];
        NSMutableArray<NSString *> *windows = [NSMutableArray arrayWithObject:@(argv[1])];
        unsigned displayID = 0;
        for (int i = 2; i < argc; i++) {
            NSString *option = @(argv[i]);
            if ([option hasPrefix:@"--also="]) [windows addObject:[option substringFromIndex:7]];
            else if ([option hasPrefix:@"--display="]) displayID = (unsigned)[[option substringFromIndex:10] intValue];
            else [options addObject:option];
        }
        if (![options isSubsetOfSet:[NSSet setWithArray:@[@"--video", @"--metrics", @"--pass-through", @"--native-hit",
                                                        @"--test-input", @"--first-mouse", @"--app-click"]]]) return 2;
        if ([options containsObject:@"--app-click"] && (![options containsObject:@"--test-input"] || windows.count != 1)) return 2;
        [ProxyApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSScreen *screen = NSScreen.screens.firstObject;
        if (displayID) {
            screen = nil;
            for (NSScreen *candidate in NSScreen.screens)
                if ([candidate.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == displayID) screen = candidate;
            if (!screen || CGDisplayIsInMirrorSet(displayID)) return 3;
        }
        NSMutableArray<ProxySession *> *sessions = [NSMutableArray array];
        for (NSString *window in windows) {
            char *end;
            const char *identifier = window.UTF8String;
            unsigned long wid = strtoul(identifier, &end, 10);
            ProxySession *session = end != identifier && !*end && wid && wid <= UINT32_MAX ?
                OpenProxy((CGWindowID)wid, screen, options, Surface.class) : nil;
            if (!session) {
                for (ProxySession *opened in sessions) [opened close];
                return 3;
            }
            [sessions addObject:session];
            if (sessions.count > 1) {
                session.panel.title = [NSString stringWithFormat:@"Parachute AX Proxy %lu", (unsigned long)sessions.count];
                NSPoint origin = session.panel.frame.origin;
                [session.panel setFrameOrigin:NSMakePoint(origin.x - 200 * (sessions.count - 1), origin.y + 80)];
            }
        }
        [NSApp run];
        for (ProxySession *session in sessions) [session close];
    }
    return 0;
}
