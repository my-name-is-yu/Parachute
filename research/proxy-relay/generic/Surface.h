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

static NSArray *HitPath(Surface *surface, NSPoint local, BOOL hitOnly) {
    Mirror *mirror = surface.mirror;
    NSRect bounds = surface.bounds;
    if (![mirror valid] || !NSPointInRect(local, bounds)) return nil;
    NSRect source = Bounds(Ref(mirror.origin));
    CGFloat x = (local.x - NSMinX(bounds)) / NSWidth(bounds);
    CGFloat y = (local.y - NSMinY(bounds)) / NSHeight(bounds);
    NSPoint point = NSMakePoint(NSMinX(source) + x * NSWidth(source),
        NSMinY(source) + (surface.isFlipped ? y : 1 - y) * NSHeight(source));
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
        if (value) status = AXUIElementSetAttributeValue(Ref(item), name, (__bridge CFTypeRef)value);
        else status = AXUIElementPerformAction(Ref(item), name);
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

@interface GenericSurface : RelaySurface
@property(nonatomic, copy) NSArray *pressed;
@property(nonatomic, strong) id textTarget;
@property(nonatomic) NSSize sourceSize;
@property(nonatomic) BOOL extra;
@property(nonatomic) BOOL readOnly;
@property(nonatomic) BOOL hitOnly;
@end

@implementation GenericSurface
- (BOOL)isAccessibilityElement { return NO; }
- (NSArray *)accessibilityChildren { return @[]; }
- (id)accessibilityHitTest:(NSPoint)point { return self; }
- (BOOL)ready {
    return !self.readOnly && self.window.isVisible && !self.window.isKeyWindow &&
        !NSApp.isActive && NSEqualSizes(self.sourceSize, Bounds(Ref(self.mirror.origin)).size);
}
- (void)mouseDown:(NSEvent *)event {
    [self receipt:event];
    self.sender = 0;
    self.textTarget = nil;
    self.dragged = NO;
    self.dragStart = [self convertPoint:event.locationInWindow fromView:nil];
    self.pressed = [self ready] ? HitPath(self, self.dragStart, self.hitOnly) : nil;
}
- (void)mouseDragged:(NSEvent *)event {
    [self receipt:event];
    self.dragged = YES;
}
- (void)mouseUp:(NSEvent *)event {
    [self receipt:event];
    NSArray *pressed = self.pressed;
    self.pressed = nil;
    if (![self ready]) return;
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.dragged) {
        if (!self.extra) return;
        for (id item in pressed) {
            if (![Read(Ref(item), @"AXRole") isEqual:@"AXSlider"]) continue;
            NSRect frame = [self.mirror map:Bounds(Ref(item)) inWindow:Bounds(Ref(self.mirror.origin))];
            NSPoint point = [self.window convertPointToScreen:event.locationInWindow];
            NSNumber *min = Read(Ref(item), @"AXMinValue"), *max = Read(Ref(item), @"AXMaxValue");
            BOOL vertical = [Read(Ref(item), @"AXOrientation") isEqual:@"AXVerticalOrientation"];
            CGFloat length = vertical ? NSHeight(frame) : NSWidth(frame);
            if (length <= 0 || ![min isKindOfClass:NSNumber.class] || ![max isKindOfClass:NSNumber.class]) break;
            double offset = vertical ? point.y - NSMinY(frame) : point.x - NSMinX(frame);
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
    if (!self.extra || !delta || ![self ready]) return;
    [self receipt:event];
    NSPoint inWindow = event.locationInWindow;
    if (event.window != self.window) {
        CGPoint p = CGEventGetLocation(event.CGEvent);
        CGFloat top = CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID()));
        inWindow = [self.window convertPointFromScreen:NSMakePoint(p.x, top - p.y)];
    }
    NSArray *path = HitPath(self, [self convertPoint:inWindow fromView:nil], self.hitOnly);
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
    for (id item in path) {
        if ([ActionNames(item) containsObject:@"AXScrollToVisible"]) {
            Apply(self.mirror, item, @"AXScrollToVisible", nil);
            return;
        }
    }
    Unsupported(@"scroll", path);
}
- (BOOL)relayKey:(NSEvent *)event sender:(int64_t)sender {
    id item = self.textTarget;
    if (![self ready] || !item || self.sender != sender || sender <= 1) return NO;
    [self receipt:event];
    if (event.type == NSEventTypeKeyUp) return YES;
    NSString *chars = event.characters;
    if (!chars.length || [chars rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) ||
        !Allowed(self.mirror, item, Front(), Read(Ref(self.mirror.app), @"AXFocusedWindow"))) return YES;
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
    NSString *updated = [text stringByReplacingCharactersInRange:NSMakeRange(range.location, range.length) withString:chars];
    if (CanSet(item, @"AXValue") && CanSet(item, @"AXSelectedTextRange")) {
        if (Apply(self.mirror, item, @"AXValue", updated) && [Read(Ref(item), @"AXValue") isEqual:updated]) {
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
