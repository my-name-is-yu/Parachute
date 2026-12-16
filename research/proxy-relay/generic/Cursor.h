static CGPoint CursorPosition(void) {
    CGEventRef event = CGEventCreate(NULL);
    CGPoint p = event ? CGEventGetLocation(event) : CGPointMake(NAN, NAN);
    if (event) CFRelease(event);
    return p;
}

@interface CursorRestore : NSObject
@property(nonatomic) CGDirectDisplayID display;
@property(nonatomic) CGPoint outside;
@property(nonatomic) uint64_t outsideAt;
@property(nonatomic) uint64_t downAt;
@property(nonatomic) int64_t sender;
- (void)sample;
- (BOOL)matches:(NSEvent *)event inWindow:(NSWindow *)window;
- (void)arm:(NSEvent *)event;
- (void)restoreAfter:(NSEvent *)event;
@end

@interface AgentCursorWarp : NSObject
@property(nonatomic, weak) NSWindow *window;
@property(nonatomic, copy) void (^deliver)(CGEventRef);
@property(nonatomic) CGPoint human;
@property(nonatomic) int64_t heldBy;
@property(nonatomic) CFMachPortRef tap;
@property(nonatomic) CFRunLoopSourceRef source;
- (BOOL)start:(CGEventTapLocation)location;
@end

static CGEventRef WarpAgentCursor(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    AgentCursorWarp *warp = (__bridge AgentCursorWarp *)context;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        warp.heldBy = 0;
        return event;
    }
    const int64_t sender = CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID);
    const CGPoint point = CGEventGetLocation(event);
    if (!sender) {
        if (type == kCGEventMouseMoved || type == kCGEventLeftMouseDragged) warp.human = point;
        return event;
    }
    NSWindow *window = warp.window;
    if (sender <= 1 || sender == getpid() || !window.isVisible || window.isKeyWindow || NSApp.isActive)
        return event;
    NSView *view = window.contentView;
    const CGFloat top = CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID()));
    const NSPoint local = [window convertPointFromScreen:NSMakePoint(point.x, top - point.y)];
    const BOOL inside = NSPointInRect([view convertPoint:local fromView:nil], view.bounds);
    const BOOL held = warp.heldBy == sender;
    if ((!inside && !held) || (warp.heldBy && !held)) return event;
    if (type == kCGEventLeftMouseDown) warp.heldBy = sender;
    if (type == kCGEventLeftMouseUp && held) warp.heldBy = 0;
    const uint64_t entered = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    const CGPoint human = warp.human;
    const CGError result = CGWarpMouseCursorPosition(human);
    const uint64_t restored = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    const uint64_t timestamp = CGEventGetTimestamp(event);
    CGEventRef copy = (type == kCGEventLeftMouseDown || (held && type != kCGEventMouseMoved))
        ? CGEventCreateCopy(event) : NULL;
    dispatch_async(dispatch_get_main_queue(), ^{
        Log(@"agent-cursor-warp", @{@"source": @(sender), @"type": @(type), @"status": @(result),
            @"human": @[@(human.x), @(human.y)], @"eventAt": @(timestamp),
            @"callbackAt": @(entered), @"restoredAt": @(restored)});
        if (copy) {
            warp.deliver(copy);
            CFRelease(copy);
        }
    });
    return NULL;
}

@implementation AgentCursorWarp
- (BOOL)start:(CGEventTapLocation)location {
    if (!CGPreflightListenEventAccess() || !CGPreflightPostEventAccess()) return NO;
    self.human = CursorPosition();
    if (!isfinite(self.human.x) || !isfinite(self.human.y)) return NO;
    const CGEventMask mask = CGEventMaskBit(kCGEventMouseMoved) | CGEventMaskBit(kCGEventLeftMouseDown) |
        CGEventMaskBit(kCGEventLeftMouseDragged) | CGEventMaskBit(kCGEventLeftMouseUp);
    self.tap = CGEventTapCreate(location, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
                               mask, WarpAgentCursor, (__bridge void *)self);
    if (!self.tap) return NO;
    self.source = CFMachPortCreateRunLoopSource(NULL, self.tap, 0);
    if (!self.source) return NO;
    CFRunLoopAddSource(CFRunLoopGetMain(), self.source, kCFRunLoopCommonModes);
    return CGEventTapIsEnabled(self.tap);
}
- (void)dealloc {
    if (_source) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), _source, kCFRunLoopCommonModes);
        CFRelease(_source);
    }
    if (_tap) CFRelease(_tap);
}
@end

@implementation CursorRestore
- (void)sample {
    CGPoint point = CursorPosition();
    if (!isfinite(point.x) || !isfinite(point.y) || !WorkspaceScreen(self.display)) return;
    if (!CGRectContainsPoint(CGDisplayBounds(self.display), point)) {
        self.outside = point;
        self.outsideAt = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        self.downAt = 0;
    }
}
- (BOOL)matches:(NSEvent *)event inWindow:(NSWindow *)window {
    CGEventRef raw = event.CGEvent;
    if (!raw || event.window != window || !WorkspaceScreen(self.display) ||
        !NSPointInRect([window.contentView convertPoint:event.locationInWindow fromView:nil],
                       window.contentView.bounds)) return NO;
    CGPoint point = CGEventGetLocation(raw), cursor = CursorPosition();
    return CGRectContainsPoint(CGDisplayBounds(self.display), point) &&
        hypot(point.x - cursor.x, point.y - cursor.y) < 2;
}
- (void)arm:(NSEvent *)event {
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    self.downAt = self.outsideAt && now - self.outsideAt < 200 * NSEC_PER_MSEC ? now : 0;
    self.sender = CGEventGetIntegerValueField(event.CGEvent, kCGEventSourceUnixProcessID);
}
- (void)restoreAfter:(NSEvent *)event {
    uint64_t down = self.downAt;
    self.downAt = 0;
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (!down || now - down > 2 * NSEC_PER_SEC || ![self matches:event inWindow:event.window] ||
        self.sender != CGEventGetIntegerValueField(event.CGEvent, kCGEventSourceUnixProcessID) ||
        CGRectContainsPoint(CGDisplayBounds(self.display), self.outside)) return;
    CGDirectDisplayID origin = 0;
    uint32_t count = 0;
    if (CGGetDisplaysWithPoint(self.outside, 1, &origin, &count) != kCGErrorSuccess || !count ||
        !CGDisplayIsActive(origin) || origin == self.display) return;
    CGError status = CGWarpMouseCursorPosition(self.outside);
    Log(@"cursor-restored", @{@"status": @(status), @"downToRestoreMs": @((now - down) / 1e6),
                              @"lastOutsideToRestoreMs": @((now - self.outsideAt) / 1e6)});
    self.outsideAt = 0;
}
@end
