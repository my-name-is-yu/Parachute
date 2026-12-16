#import "Intent.h"
#import "CDP.h"
#import "CDPWebSocket.h"

@implementation RelayIntent
@end

static NSString *const IntentTraceKey = @"ParachuteRelayIntent";

static void IntentStage(NSString *stage, NSDictionary *details) {
    NSNumber *identity = NSThread.currentThread.threadDictionary[IntentTraceKey];
    if (!identity) return;
    NSMutableDictionary *row = [details mutableCopy];
    row[@"intent"] = identity;
    row[@"stage"] = stage;
    Log(@"relay-intent", row);
}

static BOOL AXElement(id item) {
    return item && CFGetTypeID((__bridge CFTypeRef)item) == AXUIElementGetTypeID();
}

static NSArray *TargetPath(Mirror *mirror, id item) {
    NSMutableArray *path = [NSMutableArray array];
    while (AXElement(item) && path.count < 32) {
        if ([item isEqual:mirror.origin]) return path;
        pid_t pid = 0;
        if (AXUIElementGetPid(Ref(item), &pid) != kAXErrorSuccess || pid != mirror.pid ||
            [Read(Ref(item), @"AXRole") isEqual:@"AXWindow"] || [path containsObject:item]) break;
        [path addObject:item];
        item = Read(Ref(item), @"AXParent");
    }
    return nil;
}

static NSPoint SourcePoint(Surface *surface, NSPoint local) {
    NSRect bounds = surface.bounds;
    NSRect source = Bounds(Ref(surface.mirror.origin));
    CGFloat x = (local.x - NSMinX(bounds)) / NSWidth(bounds);
    CGFloat y = (local.y - NSMinY(bounds)) / NSHeight(bounds);
    return NSMakePoint(NSMinX(source) + x * NSWidth(source),
        NSMinY(source) + (surface.isFlipped ? y : 1 - y) * NSHeight(source));
}

static NSArray *HitPath(Surface *surface, NSPoint local, BOOL hitOnly) {
    Mirror *mirror = surface.mirror;
    if (![mirror valid] || !NSPointInRect(local, surface.bounds)) return nil;
    NSPoint point = SourcePoint(surface, local);
    NSArray *verified = nil;
    for (id root in @[mirror.origin, mirror.app]) {
        AXUIElementRef hit = NULL;
        AXError status = AXUIElementCopyElementAtPosition(Ref(root), point.x, point.y, &hit);
        id element = CFBridgingRelease(hit);
        NSArray *path = TargetPath(mirror, element);
        Log(@"generic-hit", @{@"status": @(status), @"inWindow": @(path != nil),
                              @"role": Read(Ref(element), @"AXRole") ?: @""});
        if (path.count && NSPointInRect(point, Bounds(Ref(element)))) {
            verified = path;
            break;
        }
    }
    if (hitOnly || (verified.count && ![@[@"AXGroup", @"AXWebArea", @"AXScrollArea", @"AXStaticText"]
            containsObject:Read(Ref(verified.firstObject), @"AXRole") ?: @""])) return verified;
    NSPoint screen = [surface.window convertPointToScreen:[surface convertPoint:local toView:nil]];
    Node *press = [mirror hit:screen operation:@"AXPress"];
    NSArray *geometric = press ? TargetPath(mirror, press.origin) : nil;
    if (geometric.count) {
        Log(@"generic-hit-fallback", @{@"role": press.accessibilityRole ?: @""});
        return geometric;
    }
    return verified;
}

static BOOL CanSet(id item, NSString *attribute) {
    Boolean writable = false;
    return AXUIElementIsAttributeSettable(Ref(item), (__bridge CFStringRef)attribute, &writable)
        == kAXErrorSuccess && writable;
}

static NSArray *ActionNames(id item) {
    CFArrayRef actions = NULL;
    if (AXUIElementCopyActionNames(Ref(item), &actions) != kAXErrorSuccess) return @[];
    return CFBridgingRelease(actions);
}

static BOOL Allowed(Mirror *mirror, id item, pid_t front, id focused) {
    if (front <= 1 || front == getpid() || ![mirror valid] ||
        !TargetPath(mirror, item).count || [Read(Ref(item), @"AXEnabled") isEqual:@NO] ||
        [Read(Ref(item), @"AXSubrole") isEqual:@"AXSecureTextField"]) return NO;
    return Front() == front && (front != mirror.pid || (focused && ![focused isEqual:mirror.origin] &&
        [Read(Ref(mirror.app), @"AXFocusedWindow") isEqual:focused]));
}

static BOOL Apply(Mirror *mirror, id item, NSString *operation, id value) {
    pid_t front = Front();
    id focused = Read(Ref(mirror.app), @"AXFocusedWindow");
    AXError status = kAXErrorActionUnsupported;
    BOOL supported = value ? CanSet(item, operation) : [ActionNames(item) containsObject:operation];
    if (supported && Allowed(mirror, item, front, focused)) {
        CFStringRef name = (__bridge CFStringRef)operation;
        IntentStage(@"target-resolved", @{@"operation": operation, @"targetWindow": @(mirror.wid)});
        if (value) status = AXUIElementSetAttributeValue(Ref(item), name, (__bridge CFTypeRef)value);
        else status = AXUIElementPerformAction(Ref(item), name);
        IntentStage(@"executor-ran", @{@"operation": operation, @"status": @(status)});
    }
    BOOL changed = Front() != front || (front == mirror.pid && focused &&
        ![Read(Ref(mirror.app), @"AXFocusedWindow") isEqual:focused]);
    if (changed) mirror.stopped = YES;
    Log(@"generic-relay", @{@"operation": operation, @"status": @(status), @"focusChanged": @(changed),
                            @"role": Read(Ref(item), @"AXRole") ?: @""});
    return status == kAXErrorSuccess && !changed;
}

static void Unsupported(NSString *operation, NSArray *path) {
    Log(@"generic-unsupported", @{@"operation": operation, @"role": Read(Ref(path.firstObject), @"AXRole") ?: @"",
                                  @"reason": path.count ? @"no supported operation" : @"no verified window hit"});
}

static NSArray *GenericElements(id root, BOOL stopAtScrollAreas) {
    NSMutableArray *pending = [NSMutableArray arrayWithObject:root];
    NSMutableArray *items = [NSMutableArray array];
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.65;
    while (pending.count) {
        if (items.count + pending.count > 384 || NSProcessInfo.processInfo.systemUptime > deadline) return nil;
        id item = pending.lastObject;
        [pending removeLastObject];
        [items addObject:item];
        if (stopAtScrollAreas && ![item isEqual:root] &&
            [@[@"AXWebArea", @"AXScrollArea"] containsObject:Read(Ref(item), @"AXRole") ?: @""]) continue;
        NSArray *children = Children(Ref(item));
        if (!children) return nil;
        for (id child in children) if (AXElement(child)) [pending addObject:child];
    }
    return items;
}

static NSArray *RangePath(Mirror *mirror, NSPoint point) {
    NSArray *winner = nil;
    for (id item in GenericElements(mirror.origin, NO)) {
        if (![Read(Ref(item), @"AXRole") isEqual:@"AXSlider"] || !NSPointInRect(point, Bounds(Ref(item)))) continue;
        NSArray *path = TargetPath(mirror, item);
        if (!path.count || winner) return nil;
        for (id ancestor in path) {
            NSString *role = Read(Ref(ancestor), @"AXRole") ?: @"";
            if ([@[@"AXWebArea", @"AXScrollArea"] containsObject:role] &&
                !NSPointInRect(point, Bounds(Ref(ancestor)))) return nil;
        }
        winner = path;
    }
    return winner;
}

static id ScrollDestination(Mirror *mirror, NSArray *path, NSPoint point, BOOL down, BOOL zeroHeight) {
    id area = nil;
    for (id item in path) {
        if ([@[@"AXWebArea", @"AXScrollArea"] containsObject:Read(Ref(item), @"AXRole") ?: @""]) {
            area = item;
            break;
        }
    }
    if (!area) return nil;
    NSRect viewport = NSIntersectionRect(Bounds(Ref(area)), Bounds(Ref(mirror.origin)));
    if (!NSPointInRect(point, viewport)) return nil;
    id best = nil;
    CGFloat distance = CGFLOAT_MAX;
    for (id item in GenericElements(area, YES)) {
        NSString *role = Read(Ref(item), @"AXRole") ?: @"";
        if (![@[@"AXButton", @"AXLink", @"AXHeading", @"AXStaticText", @"AXImage", @"AXTextField",
                @"AXTextArea", @"AXCheckBox", @"AXSlider"] containsObject:role]) continue;
        NSRect frame = Bounds(Ref(item));
        if (NSWidth(frame) <= 0 || NSHeight(frame) < 0 || (!zeroHeight && NSHeight(frame) == 0) ||
            NSMaxX(frame) <= NSMinX(viewport) || NSMinX(frame) >= NSMaxX(viewport)) continue;
        CGFloat gap = down ? NSMinY(frame) - NSMaxY(viewport) : NSMinY(viewport) - NSMaxY(frame);
        // Chrome can report offscreen controls at the viewport edge as a one-point strip.
        if ((gap < 0 && !(gap >= -1 && NSHeight(frame) <= 1)) || gap >= distance ||
            ![ActionNames(item) containsObject:@"AXScrollToVisible"]) continue;
        if (![TargetPath(mirror, item) containsObject:area]) continue;
        best = item;
        distance = gap;
    }
    if (zeroHeight && best) {
        NSRect frame = Bounds(Ref(best));
        Log(@"generic-scroll-destination", @{@"height": @(NSHeight(frame)), @"gap": @(distance)});
    }
    return best;
}

static BOOL TextIndex(id item, NSPoint point, CFIndex *index) {
    AXValueRef position = AXValueCreate(kAXValueCGPointType, &point);
    if (!position) return NO;
    CFTypeRef raw = NULL;
    AXError status = AXUIElementCopyParameterizedAttributeValue(Ref(item), CFSTR("AXRangeForPosition"), position, &raw);
    CFRelease(position);
    id value = CFBridgingRelease(raw);
    CFRange range;
    Log(@"generic-selection-position", @{@"status": @(status)});
    if (status != kAXErrorSuccess || !value || CFGetTypeID((__bridge CFTypeRef)value) != AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)value, kAXValueCFRangeType, &range) || range.location < 0) return NO;
    *index = range.location;
    return YES;
}

@interface GenericSurface : RelaySurface
@property(nonatomic, copy) NSArray *pressed;
@property(nonatomic, copy) NSArray *rangePath;
@property(nonatomic, strong) id textTarget;
@property(nonatomic) NSSize sourceSize;
@property(nonatomic) BOOL extra;
@property(nonatomic) BOOL readOnly;
@property(nonatomic) BOOL hitOnly;
@property(nonatomic) BOOL chromeGestures;
@property(nonatomic) BOOL zeroHeightScroll;
@property(nonatomic) BOOL selectionDrag;
@property(nonatomic) BOOL axTextProxy;
@property(nonatomic, copy) NSArray<Node *> *axTextNodes;
@property(nonatomic, weak) Node *axTextFocus;
@property(nonatomic) NSTimeInterval axTextChecked;
@property(nonatomic, strong) id<RelayExecutor> executor;
@property(nonatomic, strong) id<CDPVideoRelay> cdp;
@property(nonatomic) BOOL traceIntents;
@property(nonatomic) BOOL editIntents;
@property(nonatomic, copy) NSString *relayClipboard;
@property(nonatomic) int64_t clipboardSender;
@property(nonatomic, strong) id undoTarget;
@property(nonatomic, copy) NSString *undoBefore;
@property(nonatomic, copy) NSString *undoAfter;
@property(nonatomic) int64_t undoSender;
@property(nonatomic, strong) NSMutableArray<NSValue *> *dragPoints;
- (BOOL)ready;
- (BOOL)dispatchIntent:(RelayIntent *)intent;
- (BOOL)executeAXIntent:(RelayIntent *)intent;
- (BOOL)executeTextWrite:(RelayIntent *)intent;
@end

@interface AXRelayExecutor : NSObject <RelayExecutor>
@property(nonatomic, weak) GenericSurface *surface;
@end

@implementation AXRelayExecutor
- (BOOL)executeIntent:(RelayIntent *)intent { return [self.surface executeAXIntent:intent]; }
@end

static NSRect EditableTextFrame(Mirror *mirror, id item) {
    NSString *role = Read(Ref(item), @"AXRole") ?: @"";
    if (![@[@"AXTextField", @"AXTextArea"] containsObject:role] ||
        [Read(Ref(item), @"AXSubrole") isEqual:@"AXSecureTextField"] || [Read(Ref(item), @"AXEnabled") isEqual:@NO])
        return NSZeroRect;
    NSArray *path = TargetPath(mirror, item);
    if (!path.count) return NSZeroRect;
    NSRect frame = NSIntersectionRect(Bounds(Ref(item)), Bounds(Ref(mirror.origin)));
    for (id ancestor in path) {
        if ([@[@"AXWebArea", @"AXScrollArea"] containsObject:Read(Ref(ancestor), @"AXRole") ?: @""])
            frame = NSIntersectionRect(frame, Bounds(Ref(ancestor)));
    }
    if (NSWidth(frame) <= 1 || NSHeight(frame) <= 1 ||
        (!CanSet(item, @"AXValue") && !CanSet(item, @"AXSelectedText"))) return NSZeroRect;
    return frame;
}

@interface TextProxyNode : Node
@property(nonatomic, copy) NSString *intentIdentifier;
@end

@implementation TextProxyNode
- (GenericSurface *)textSurface { return (GenericSurface *)self.mirror.surface; }
- (BOOL)isAccessibilityElement {
    return !self.detached && self.textSurface.axTextProxy && [self.mirror valid] &&
        !NSIsEmptyRect(EditableTextFrame(self.mirror, self.origin));
}
- (NSArray *)accessibilityChildren { return @[]; }
- (NSArray<NSString *> *)actions { return @[]; }
- (NSRect)accessibilityFrame {
    return [self isAccessibilityElement] ?
        [self.mirror map:EditableTextFrame(self.mirror, self.origin) inWindow:Bounds(Ref(self.mirror.origin))] : NSZeroRect;
}
- (id)accessibilityValue { return [self isAccessibilityElement] ? [super accessibilityValue] : nil; }
- (NSRange)accessibilitySelectedTextRange {
    return [self isAccessibilityElement] ? [super accessibilitySelectedTextRange] : NSMakeRange(NSNotFound, 0);
}
- (NSString *)accessibilitySelectedText {
    NSString *text = self.accessibilityValue;
    NSRange range = self.accessibilitySelectedTextRange;
    if (![text isKindOfClass:NSString.class] || range.location > text.length ||
        range.length > text.length - range.location) return nil;
    return [text substringWithRange:range];
}
- (BOOL)isAccessibilityFocused {
    return [self isAccessibilityElement] && self.textSurface.axTextFocus == self;
}
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector {
    NSString *operation = Selectors()[NSStringFromSelector(selector)];
    if (!operation && selector != @selector(setAccessibilityFocused:))
        return [super isAccessibilitySelectorAllowed:selector];
    if (![self.textSurface ready] || ![self isAccessibilityElement]) return NO;
    if (selector == @selector(setAccessibilityFocused:)) return YES;
    if (selector == @selector(setAccessibilitySelectedText:))
        return CanSet(self.origin, operation) ||
            (CanSet(self.origin, @"AXValue") && self.accessibilitySelectedTextRange.location != NSNotFound);
    return (selector == @selector(setAccessibilityValue:) || selector == @selector(setAccessibilitySelectedTextRange:)) &&
        CanSet(self.origin, operation);
}
- (void)setAccessibilityFocused:(BOOL)focused {
    [self relay:@"AXFocused" value:@(focused) path:@"ax"];
}
- (BOOL)writeProxyFocus:(BOOL)focused {
    GenericSurface *surface = self.textSurface;
    BOOL accepted = [surface ready] && [self isAccessibilityElement] &&
        Allowed(self.mirror, self.origin, Front(), Read(Ref(self.mirror.app), @"AXFocusedWindow"));
    if (accepted) {
        if (focused) surface.axTextFocus = self;
        else if (surface.axTextFocus == self) surface.axTextFocus = nil;
    }
    Log(@"generic-ax-text-write", @{@"attribute": @"AXFocused", @"path": @"proxy-only", @"accepted": @(accepted)});
    return accepted;
}
- (BOOL)relay:(NSString *)name value:(id)value path:(NSString *)path {
    RelayIntent *intent = [RelayIntent new];
    intent.kind = RelayTextWrite;
    intent.attribute = name;
    intent.elementIdentifier = self.intentIdentifier;
    intent.value = value;
    if ([value isKindOfClass:NSString.class]) intent.text = value;
    intent.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    NSRect frame = self.accessibilityFrame;
    GenericSurface *surface = self.textSurface;
    intent.proxyPoint = [surface convertPoint:[surface.window convertPointFromScreen:
        NSMakePoint(NSMidX(frame), NSMidY(frame))] fromView:nil];
    intent.targetPoint = SourcePoint(surface, intent.proxyPoint);
    return [surface dispatchIntent:intent];
}
- (BOOL)write:(NSString *)name value:(id)value {
    if ([name isEqual:@"AXFocused"]) return [self writeProxyFocus:[value boolValue]];
    Mirror *mirror = self.mirror;
    id item = self.origin;
    BOOL accepted = NO;
    NSString *route = @"direct";
    if ([self.textSurface ready] && [self isAccessibilityElement]) {
        if ([name isEqual:@"AXValue"] && [value isKindOfClass:NSString.class]) {
            accepted = Apply(mirror, item, name, value);
        } else if ([name isEqual:@"AXSelectedTextRange"] && value) {
            CFRange range;
            NSString *text = self.accessibilityValue;
            if ([text isKindOfClass:NSString.class] &&
                AXValueGetValue((__bridge AXValueRef)value, kAXValueCFRangeType, &range) &&
                range.location >= 0 && range.length >= 0 && (NSUInteger)range.location <= text.length &&
                (NSUInteger)range.length <= text.length - (NSUInteger)range.location)
                accepted = Apply(mirror, item, name, value);
        } else if ([name isEqual:@"AXSelectedText"] && [value isKindOfClass:NSString.class]) {
            NSString *text = self.accessibilityValue;
            NSRange range = self.accessibilitySelectedTextRange;
            if ([text isKindOfClass:NSString.class] && range.location <= text.length &&
                range.length <= text.length - range.location && CanSet(item, @"AXValue")) {
                route = @"value-replacement";
                NSString *updated = [text stringByReplacingCharactersInRange:range withString:value];
                accepted = Apply(mirror, item, @"AXValue", updated);
                if (accepted && [self.accessibilityValue isEqual:updated] && CanSet(item, @"AXSelectedTextRange")) {
                    CFRange caret = CFRangeMake(range.location + [(NSString *)value length], 0);
                    id next = CFBridgingRelease(AXValueCreate(kAXValueCFRangeType, &caret));
                    if (next) Apply(mirror, item, @"AXSelectedTextRange", next);
                }
            } else accepted = Apply(mirror, item, name, value);
        }
    }
    Log(@"generic-ax-text-write", @{@"attribute": name, @"path": route, @"accepted": @(accepted)});
    return accepted;
}
@end

@implementation GenericSurface
- (BOOL)dispatchIntent:(RelayIntent *)intent {
    if (!_executor) {
        AXRelayExecutor *executor = [AXRelayExecutor new];
        executor.surface = self;
        _executor = executor;
    }
    NSMutableDictionary *context = NSThread.currentThread.threadDictionary;
    id prior = context[IntentTraceKey];
    if (self.traceIntents && intent.kind != RelayPointerDown && intent.kind != RelayKeyUp)
        context[IntentTraceKey] = @(intent.timestamp);
    @try {
        IntentStage(@"received", @{@"inputKind": @(intent.kind), @"proxyWindow": @(self.window.windowNumber),
                    @"targetWindow": @(self.mirror.wid)});
        BOOL consumed = [_executor executeIntent:intent];
        IntentStage(@"dispatch-returned", @{@"consumed": @(consumed)});
        return consumed;
    } @finally {
        if (prior) context[IntentTraceKey] = prior;
        else [context removeObjectForKey:IntentTraceKey];
    }
}
- (RelayIntent *)eventIntent:(NSEvent *)event kind:(RelayIntentKind)kind point:(NSPoint)point {
    RelayIntent *intent = [RelayIntent new];
    intent.kind = kind;
    intent.proxyPoint = point;
    intent.targetPoint = self.cdp ? [self cdpPoint:point] : SourcePoint(self, point);
    if (self.cdp && kind == RelayPointerDown) intent.clickCount = event.clickCount;
    intent.modifiers = event.modifierFlags;
    intent.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    return intent;
}
- (NSPoint)cdpPoint:(NSPoint)point {
    return NSMakePoint(point.x / NSWidth(self.bounds), 1 - point.y / NSHeight(self.bounds));
}
- (void)drawRect:(NSRect)dirtyRect {
    if (!self.cdp.frame) [super drawRect:dirtyRect];
    else [self.cdp.frame drawInRect:self.bounds fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1];
}
- (BOOL)executeTextWrite:(RelayIntent *)intent {
    for (TextProxyNode *target in self.axTextNodes) {
        if ([target.intentIdentifier isEqual:intent.elementIdentifier])
            return [target write:intent.attribute value:intent.value];
    }
    return NO;
}
- (BOOL)executeAXIntent:(RelayIntent *)intent {
    switch (intent.kind) {
        case RelayPointerHover: case RelayPointerMove: return NO;
        case RelayPointerDown: [self executePointerDown:intent]; return YES;
        case RelayClick: case RelayDrag: [self executePointerUp:intent]; return YES;
        case RelayScroll: [self executeScroll:intent]; return YES;
        case RelayKeyDown: case RelayKeyUp: return [self executeKey:intent];
        case RelayTextWrite: return [self executeTextWrite:intent];
    }
    return NO;
}
- (BOOL)isAccessibilityElement { return self.axTextProxy; }
- (NSArray *)accessibilityChildren {
    if (!self.axTextProxy || !self.window.isVisible || ![self.mirror valid]) return @[];
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (self.axTextNodes && now - self.axTextChecked < 0.35) return self.axTextNodes;
    NSMapTable *previous = [NSMapTable strongToStrongObjectsMapTable];
    for (Node *node in self.axTextNodes) [previous setObject:node forKey:node.origin];
    NSMutableArray *nodes = [NSMutableArray array];
    NSArray *items = GenericElements(self.mirror.origin, NO);
    for (id item in items) {
        if (nodes.count >= 48) break;
        if (NSIsEmptyRect(EditableTextFrame(self.mirror, item))) continue;
        TextProxyNode *node = [previous objectForKey:item];
        if (node) [previous removeObjectForKey:item];
        else {
            node = [TextProxyNode new];
            node.intentIdentifier = NSUUID.UUID.UUIDString;
            node.mirror = self.mirror;
            node.parent = self;
            node.origin = item;
            node.depth = 1;
        }
        [nodes addObject:node];
    }
    for (Node *node in previous.objectEnumerator) {
        if (self.axTextFocus == node) self.axTextFocus = nil;
        node.detached = YES;
    }
    self.axTextNodes = nodes;
    self.axTextChecked = NSProcessInfo.processInfo.systemUptime;
    Log(@"generic-ax-text-discovery", @{@"scanned": @(items.count), @"fields": @(nodes.count)});
    return nodes;
}
- (id)accessibilityHitTest:(NSPoint)point {
    for (Node *node in self.accessibilityChildren) {
        if (NSPointInRect(point, node.accessibilityFrame)) return node;
    }
    return self;
}
- (BOOL)ready {
    if (self.readOnly || !self.window.isVisible || self.window.isKeyWindow ||
        NSApp.isActive || !NSEqualSizes(self.sourceSize, Bounds(Ref(self.mirror.origin)).size)) return NO;
    if (self.cdp && Front() == self.mirror.pid) {
        id focused = Read(Ref(self.mirror.app), @"AXFocusedWindow");
        return focused && ![focused isEqual:self.mirror.origin];
    }
    return YES;
}
- (void)mouseDown:(NSEvent *)event {
    [self receipt:event];
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    self.dragPoints = [NSMutableArray arrayWithObject:[NSValue valueWithPoint:local]];
    if (self.cdp) {
        if (![self ready]) return;
        self.dragStart = local;
        self.dragged = NO;
    }
    [self dispatchIntent:[self eventIntent:event kind:RelayPointerDown point:local]];
}
- (void)executePointerDown:(RelayIntent *)intent {
    self.sender = 0;
    self.textTarget = nil;
    self.dragged = NO;
    self.dragStart = intent.proxyPoint;
    self.pressed = [self ready] ? HitPath(self, self.dragStart, self.hitOnly) : nil;
    self.rangePath = nil;
}
- (void)mouseMoved:(NSEvent *)event {
    [super mouseMoved:event];
    if ([self.cdp respondsToSelector:@selector(streamsPointer)] && [self.cdp streamsPointer] && [self ready])
        [self dispatchIntent:[self eventIntent:event kind:RelayPointerHover
            point:[self convertPoint:event.locationInWindow fromView:nil]]];
}
- (void)mouseDragged:(NSEvent *)event {
    [self receipt:event];
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.dragPoints.count < 128)
        [self.dragPoints addObject:[NSValue valueWithPoint:point]];
    if (!self.cdp && !self.dragged && self.chromeGestures && !self.hitOnly && [self ready] &&
        NSPointInRect(self.dragStart, self.bounds))
        self.rangePath = RangePath(self.mirror, SourcePoint(self, self.dragStart));
    self.dragged = YES;
    if (self.dragPoints && [self.cdp respondsToSelector:@selector(streamsPointer)] && [self.cdp streamsPointer] && [self ready])
        [self dispatchIntent:[self eventIntent:event kind:RelayPointerMove point:point]];
}
- (void)mouseUp:(NSEvent *)event {
    [self receipt:event];
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    RelayIntent *intent = [self eventIntent:event kind:self.dragged ? RelayDrag : RelayClick point:local];
    intent.clickCount = event.clickCount;
    [self.dragPoints addObject:[NSValue valueWithPoint:local]];
    if (self.cdp) {
        if (![self ready]) return;
        NSMutableArray *points = [NSMutableArray array];
        for (NSValue *value in self.dragPoints) [points addObject:[NSValue valueWithPoint:[self cdpPoint:value.pointValue]]];
        intent.dragPath = points;
    } else intent.dragPath = self.dragPoints;
    self.dragPoints = nil;
    [self dispatchIntent:intent];
}
- (void)executePointerUp:(RelayIntent *)intent {
    NSArray *pressed = self.pressed;
    self.pressed = nil;
    if (![self ready]) return;
    NSPoint local = intent.proxyPoint;
    if (intent.kind == RelayDrag) {
        if (self.selectionDrag && NSPointInRect(local, self.bounds)) {
            NSArray *released = HitPath(self, local, self.hitOnly);
            for (id item in pressed) {
                NSString *role = Read(Ref(item), @"AXRole");
                if (![@[@"AXTextField", @"AXTextArea"] containsObject:role ?: @""] ||
                    ![released containsObject:item]) continue;
                CFIndex start, end;
                NSString *value = Read(Ref(item), @"AXValue");
                if (Allowed(self.mirror, item, Front(), Read(Ref(self.mirror.app), @"AXFocusedWindow")) &&
                    [value isKindOfClass:NSString.class] && TextIndex(item, SourcePoint(self, self.dragStart), &start) &&
                    TextIndex(item, SourcePoint(self, local), &end) && start != end &&
                    (NSUInteger)MAX(start, end) <= value.length) {
                    CFRange range = CFRangeMake(MIN(start, end), MAX(start, end) - MIN(start, end));
                    id selection = CFBridgingRelease(AXValueCreate(kAXValueCFRangeType, &range));
                    if (selection) Apply(self.mirror, item, @"AXSelectedTextRange", selection);
                } else Unsupported(@"selection-drag", @[item]);
                return;
            }
        }
        if (!self.extra && !self.chromeGestures) return;
        NSArray *range = self.rangePath ?: pressed;
        self.rangePath = nil;
        for (id item in range) {
            if (![Read(Ref(item), @"AXRole") isEqual:@"AXSlider"]) continue;
            NSRect frame = [self.mirror map:Bounds(Ref(item)) inWindow:Bounds(Ref(self.mirror.origin))];
            NSPoint point = [self.window convertPointToScreen:[self convertPoint:local toView:nil]];
            NSNumber *min = Read(Ref(item), @"AXMinValue"), *max = Read(Ref(item), @"AXMaxValue");
            BOOL vertical = [Read(Ref(item), @"AXOrientation") isEqual:@"AXVerticalOrientation"];
            CGFloat length = vertical ? NSHeight(frame) : NSWidth(frame);
            if (length <= 0 || ![min isKindOfClass:NSNumber.class] || ![max isKindOfClass:NSNumber.class]) break;
            double offset = vertical ? point.y - NSMinY(frame) : point.x - NSMinX(frame);
            if (self.chromeGestures) {
                CGFloat delta = vertical ? local.y - self.dragStart.y : local.x - self.dragStart.x;
                NSString *action = delta > 0 ? @"AXIncrement" : @"AXDecrement";
                if (fabs(delta) < 2) return;
                if ([ActionNames(item) containsObject:action]) {
                    Apply(self.mirror, item, action, nil);
                    return;
                }
            }
            Apply(self.mirror, item, @"AXValue", @(min.doubleValue + fmax(0, fmin(1, offset / length)) *
                  (max.doubleValue - min.doubleValue)));
            return;
        }
        Unsupported(@"drag", pressed);
        return;
    }
    if (hypot(local.x - self.dragStart.x, local.y - self.dragStart.y) >= 2) return;
    NSArray *released = HitPath(self, local, self.hitOnly);
    for (id item in pressed) {
        if (![released containsObject:item]) continue;
        NSString *role = Read(Ref(item), @"AXRole") ?: @"";
        if (self.extra && [@[@"AXTextField", @"AXTextArea", @"AXComboBox"] containsObject:role]) {
            if (Allowed(self.mirror, item, Front(), Read(Ref(self.mirror.app), @"AXFocusedWindow")))
                self.textTarget = item;
            return;
        }
        NSArray *actions = ActionNames(item);
        for (NSString *name in @[@"AXPress", @"AXConfirm"]) {
            if ([actions containsObject:name]) {
                Apply(self.mirror, item, name, nil);
                return;
            }
        }
        if ([@[@"AXRow", @"AXCell", @"AXTab"] containsObject:role] && CanSet(item, @"AXSelected")) {
            Apply(self.mirror, item, @"AXSelected", @YES);
            return;
        }
    }
    Unsupported(@"click", released);
}
- (void)relayScroll:(NSEvent *)event delta:(CGFloat)delta {
    if ((!self.cdp && ((!self.extra && !self.chromeGestures) || !delta)) || ![self ready]) return;
    [self receipt:event];
    NSPoint inWindow = event.locationInWindow;
    if (event.window != self.window) {
        CGPoint p = CGEventGetLocation(event.CGEvent);
        CGFloat top = CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID()));
        inWindow = [self.window convertPointFromScreen:NSMakePoint(p.x, top - p.y)];
    }
    NSPoint local = [self convertPoint:inWindow fromView:nil];
    RelayIntent *intent = [self eventIntent:event kind:RelayScroll point:local];
    intent.scrollDelta = delta;
    if (self.cdp) {
        intent.scrollDelta = -event.scrollingDeltaY;
        intent.scrollDeltaX = -event.scrollingDeltaX;
    }
    [self dispatchIntent:intent];
}
- (void)executeScroll:(RelayIntent *)intent {
    NSPoint local = intent.proxyPoint;
    CGFloat delta = intent.scrollDelta;
    NSArray *path = HitPath(self, local, self.hitOnly);
    NSString *step = delta < 0 ? @"AXIncrement" : @"AXDecrement";
    NSString *page = delta < 0 ? @"AXScrollDownByPage" : @"AXScrollUpByPage";
    for (id item in path) {
        id bar = [Read(Ref(item), @"AXRole") isEqual:@"AXScrollBar"] ? item : Read(Ref(item), @"AXVerticalScrollBar");
        if (AXElement(bar) && TargetPath(self.mirror, bar).count) {
            if ([ActionNames(bar) containsObject:step]) {
                Apply(self.mirror, bar, step, nil);
                return;
            }
            NSNumber *value = Read(Ref(bar), @"AXValue");
            if ([value isKindOfClass:NSNumber.class] && CanSet(bar, @"AXValue")) {
                Apply(self.mirror, bar, @"AXValue", @(fmax(0, fmin(1, value.doubleValue - delta / 20.0))));
                return;
            }
        }
        if ([ActionNames(item) containsObject:page]) {
            Apply(self.mirror, item, page, nil);
            return;
        }
    }
    if (self.chromeGestures) {
        id destination = ScrollDestination(self.mirror, path, intent.targetPoint, delta < 0, self.zeroHeightScroll);
        if (destination) Apply(self.mirror, destination, @"AXScrollToVisible", nil);
        else Unsupported(@"scroll", path);
        return;
    }
    for (id item in path) {
        if ([ActionNames(item) containsObject:@"AXScrollToVisible"]) {
            Apply(self.mirror, item, @"AXScrollToVisible", nil);
            return;
        }
    }
    Unsupported(@"scroll", path);
}
- (BOOL)relayKey:(NSEvent *)event sender:(int64_t)sender {
    if (![self ready] || (!self.cdp && !self.textTarget) || self.sender != sender || sender <= 1) return NO;
    [self receipt:event];
    RelayIntent *intent = [self eventIntent:event kind:event.type == NSEventTypeKeyUp ? RelayKeyUp : RelayKeyDown
                                      point:self.dragStart];
    intent.sender = sender;
    intent.text = event.characters;
    intent.keyCode = event.keyCode;
    return [self dispatchIntent:intent];
}
- (BOOL)executeKey:(RelayIntent *)intent {
    id item = self.textTarget;
    if (![self ready] || !item || self.sender != intent.sender || intent.sender <= 1) return NO;
    if (intent.kind == RelayKeyUp) return YES;
    NSString *chars = intent.text;
    NSEventModifierFlags modifiers = intent.modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
        NSEventModifierFlagOption | NSEventModifierFlagShift);
    BOOL ordinaryText = chars.length &&
        [chars rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound;
    if (!self.editIntents && (!ordinaryText ||
        (modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)))) return YES;
    if (!Allowed(self.mirror, item, Front(), Read(Ref(self.mirror.app), @"AXFocusedWindow"))) return YES;
    NSString *text = Read(Ref(item), @"AXValue");
    id selected = Read(Ref(item), @"AXSelectedTextRange");
    CFRange range;
    if (![text isKindOfClass:NSString.class] || !selected ||
        CFGetTypeID((__bridge CFTypeRef)selected) != AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)selected, kAXValueCFRangeType, &range) ||
        range.location < 0 || range.length < 0 || (NSUInteger)range.location > text.length ||
        (NSUInteger)range.length > text.length - (NSUInteger)range.location) {
        Unsupported(@"text", @[item]);
        return YES;
    }
    if (self.editIntents && intent.keyCode == kVK_Tab && !(modifiers & ~NSEventModifierFlagShift)) {
        NSMutableArray *fields = [NSMutableArray array];
        for (id field in GenericElements(self.mirror.origin, NO)) {
            if (!NSIsEmptyRect(EditableTextFrame(self.mirror, field))) [fields addObject:field];
        }
        NSUInteger current = [fields indexOfObject:item];
        if (current != NSNotFound && fields.count > 1) {
            NSUInteger next = (current + (modifiers ? fields.count - 1 : 1)) % fields.count;
            self.textTarget = fields[next];
        }
        return YES;
    }
    if (self.editIntents && modifiers == NSEventModifierFlagCommand) {
        switch (intent.keyCode) {
            case kVK_ANSI_A: {
                CFRange all = CFRangeMake(0, text.length);
                id value = CFBridgingRelease(AXValueCreate(kAXValueCFRangeType, &all));
                if (value) Apply(self.mirror, item, @"AXSelectedTextRange", value);
                return YES;
            }
            case kVK_ANSI_C:
                self.relayClipboard = [text substringWithRange:NSMakeRange(range.location, range.length)];
                self.clipboardSender = intent.sender;
                return YES;
            case kVK_ANSI_V:
                if (self.clipboardSender != intent.sender || !self.relayClipboard.length) return YES;
                chars = self.relayClipboard;
                ordinaryText = YES;
                modifiers = 0;
                break;
            case kVK_ANSI_Z:
                if (self.undoSender == intent.sender && [item isEqual:self.undoTarget] && [text isEqual:self.undoAfter]) {
                    NSString *before = self.undoBefore;
                    self.undoTarget = nil;
                    self.undoBefore = self.undoAfter = nil;
                    Apply(self.mirror, item, @"AXValue", before);
                }
                return YES;
        }
    }
    if (self.editIntents && !modifiers && (intent.keyCode == kVK_LeftArrow || intent.keyCode == kVK_RightArrow)) {
        NSUInteger position = range.location;
        if (intent.keyCode == kVK_LeftArrow && !range.length && position)
            position = [text rangeOfComposedCharacterSequenceAtIndex:position - 1].location;
        if (intent.keyCode == kVK_RightArrow) {
            position += range.length;
            if (!range.length && position < text.length)
                position = NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:position]);
        }
        CFRange caret = CFRangeMake(position, 0);
        id value = CFBridgingRelease(AXValueCreate(kAXValueCFRangeType, &caret));
        if (value) Apply(self.mirror, item, @"AXSelectedTextRange", value);
        return YES;
    }
    if (self.editIntents && !modifiers && (intent.keyCode == kVK_Return || intent.keyCode == kVK_ANSI_KeypadEnter)) {
        if ([ActionNames(item) containsObject:@"AXConfirm"]) Apply(self.mirror, item, @"AXConfirm", nil);
        else Unsupported(@"Return", @[item]);
        return YES;
    }
    if (!ordinaryText ||
        (modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))) return YES;
    NSString *updated = [text stringByReplacingCharactersInRange:NSMakeRange(range.location, range.length) withString:chars];
    if (CanSet(item, @"AXValue") && CanSet(item, @"AXSelectedTextRange")) {
        if (Apply(self.mirror, item, @"AXValue", updated)) {
            if (self.editIntents) {
                self.undoTarget = item;
                self.undoBefore = text;
                self.undoAfter = updated;
                self.undoSender = intent.sender;
            }
            if (![Read(Ref(item), @"AXValue") isEqual:updated]) return YES;
            CFRange caret = CFRangeMake(range.location + (CFIndex)chars.length, 0);
            id next = CFBridgingRelease(AXValueCreate(kAXValueCFRangeType, &caret));
            if (next) Apply(self.mirror, item, @"AXSelectedTextRange", next);
        }
    } else if (CanSet(item, @"AXSelectedText")) {
        Apply(self.mirror, item, @"AXSelectedText", chars);
    } else Unsupported(@"text", @[item]);
    return YES;
}
@end
