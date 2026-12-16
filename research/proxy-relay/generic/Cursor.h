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
