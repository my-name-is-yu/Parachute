#import "Workspace.h"
#import "WorkspaceDisplay.h"
#import <ApplicationServices/ApplicationServices.h>

static const NSUInteger LogLimit = 12000;

static NSArray<NSDictionary *> *WindowRows(CGWindowListOption options, CGWindowID window) {
    return CFBridgingRelease(CGWindowListCopyWindowInfo(options, window));
}

static id FocusedWindow(pid_t pid) {
    if (pid <= 1) return nil;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    if (!app) return nil;
    AXUIElementSetMessagingTimeout(app, .08);
    CFTypeRef focused = NULL;
    AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &focused);
    CFRelease(app);
    return CFBridgingRelease(focused);
}

static NSDictionary *Origin(CGWindowID window) {
    return WindowRows(kCGWindowListOptionIncludingWindow, window).firstObject;
}

static BOOL RestoreOrigin(CGWindowID wid, NSDictionary *before) {
    NSDictionary *now = Origin(wid);
    NSNumber *owner = before[(__bridge NSString *)kCGWindowOwnerPID];
    if (!owner || ![now[(__bridge NSString *)kCGWindowOwnerPID] isEqual:owner] ||
        NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != getpid()) return NO;
    CGRect actual, target;
    NSDictionary *currentBounds = now[(__bridge NSString *)kCGWindowBounds];
    NSDictionary *oldBounds = before[(__bridge NSString *)kCGWindowBounds];
    if (!currentBounds || !oldBounds ||
        !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)currentBounds, &actual) ||
        !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)oldBounds, &target)) return NO;
    AXUIElementRef app = AXUIElementCreateApplication(owner.intValue);
    if (!app) return NO;
    AXUIElementSetMessagingTimeout(app, .12);
    CFTypeRef result = NULL;
    AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &result);
    CFRelease(app);
    NSArray *windows = CFBridgingRelease(result);
    AXUIElementRef match = NULL;
    for (id item in windows) {
        AXUIElementRef window = (__bridge AXUIElementRef)item;
        CFTypeRef pos = NULL, size = NULL;
        AXUIElementCopyAttributeValue(window, kAXPositionAttribute, &pos);
        AXUIElementCopyAttributeValue(window, kAXSizeAttribute, &size);
        CGPoint p;
        CGSize s;
        BOOL equal = pos && size && CFGetTypeID(pos) == AXValueGetTypeID() && CFGetTypeID(size) == AXValueGetTypeID() &&
            AXValueGetValue(pos, kAXValueCGPointType, &p) && AXValueGetValue(size, kAXValueCGSizeType, &s) &&
            CGRectEqualToRect((CGRect){p, s}, actual);
        if (pos) CFRelease(pos);
        if (size) CFRelease(size);
        if (!equal) continue;
        if (match) return NO;
        match = window;
    }
    if (!match || ![now isEqual:Origin(wid)] || NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != getpid()) return NO;
    CFTypeRef size = AXValueCreate(kAXValueCGSizeType, &target.size);
    CFTypeRef position = AXValueCreate(kAXValueCGPointType, &target.origin);
    AXError resized = CGSizeEqualToSize(actual.size, target.size) ? kAXErrorSuccess : AXUIElementSetAttributeValue(match, kAXSizeAttribute, size);
    AXError moved = CGPointEqualToPoint(actual.origin, target.origin) ? kAXErrorSuccess : AXUIElementSetAttributeValue(match, kAXPositionAttribute, position);
    if (size) CFRelease(size);
    if (position) CFRelease(position);
    return resized == kAXErrorSuccess && moved == kAXErrorSuccess;
}

static NSDictionary *Snapshot(CGWindowID origin) {
    pid_t front = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    pid_t owner = [Origin(origin)[(__bridge NSString *)kCGWindowOwnerPID] intValue];
    NSMutableArray *order = [NSMutableArray array];
    for (NSDictionary *row in WindowRows(kCGWindowListOptionOnScreenOnly, kCGNullWindowID)) {
        NSNumber *pid = row[(__bridge NSString *)kCGWindowOwnerPID];
        if ((pid.intValue == owner || pid.intValue == front) &&
            [row[(__bridge NSString *)kCGWindowLayer] isEqual:@0])
            [order addObject:row[(__bridge NSString *)kCGWindowNumber]];
    }
    return @{@"front": @(front), @"order": order};
}

@interface Workspace : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property(nonatomic, copy) id<WorkspaceProxy> (^openProxy)(CGWindowID, NSScreen *, BOOL);
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSPopUpButton *picker;
@property(nonatomic, strong) NSButton *startButton;
@property(nonatomic, strong) NSButton *keyMode;
@property(nonatomic, strong) NSTextField *status;
@property(nonatomic, copy) NSArray<NSDictionary *> *candidates;
@property(nonatomic, strong) id display;
@property(nonatomic, strong) id<WorkspaceProxy> proxy;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *events;
@property(nonatomic) NSUInteger discarded;
@property(nonatomic) NSUInteger epoch;
@property(nonatomic) CGWindowID origin;
@property(nonatomic, strong) NSDictionary *baseline;
@property(nonatomic, strong) id focused;
@property(nonatomic) CGPoint pointer;
@property(nonatomic) uint64_t lastInput;
@property(nonatomic) BOOL cursorReported;
- (void)record:(NSDictionary *)event;
@end

static Workspace *Active;

BOOL WorkspaceIsRunning(void) { return Active != nil; }
void WorkspaceRecord(NSDictionary *row) { [Active record:row]; }

@implementation Workspace
- (void)record:(NSDictionary *)event {
    if ([_events count] == LogLimit) {
        [_events removeObjectsInRange:NSMakeRange(0, 1000)];
        _discarded += 1000;
    }
    [_events addObject:event];
    if ([event[@"kind"] isEqual:@"input-path"] || [event[@"kind"] isEqual:@"relay"]) {
        _lastInput = [event[@"t"] unsignedLongLongValue];
        _cursorReported = NO;
    }
    if ([event[@"kind"] isEqual:@"video-error"] || [event[@"kind"] isEqual:@"video-missing"] ||
        [event[@"kind"] isEqual:@"video-stopped"] || [event[@"kind"] isEqual:@"video-permission"])
        _status.stringValue = @"Video unavailable. See exported metadata, or restore and try another window.";
}
- (void)emit:(NSString *)kind details:(NSDictionary *)details {
    NSMutableDictionary *row = [details mutableCopy];
    row[@"kind"] = kind;
    row[@"t"] = @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
    [self record:row];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _events = [NSMutableArray array];
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 580, 265)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"Parachute Proxy Lab";
    _window.delegate = self;
    _window.releasedWhenClosed = NO;
    _picker = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _startButton = [NSButton buttonWithTitle:@"Create workspace" target:self action:@selector(start:)];
    _startButton.keyEquivalent = @"\r";
    _keyMode = [NSButton checkboxWithTitle:@"Allow proxy keyboard focus (may interrupt your typing)"
                                   target:nil action:NULL];
    _status = [NSTextField wrappingLabelWithString:@"Choose a disposable or non-sensitive window."];
    NSTextField *instructions = [NSTextField wrappingLabelWithString:
        @"Ask Skydive to operate Parachute AX Proxy on the extended display. Keep the original window in place."];
    NSStackView *actions = [NSStackView stackViewWithViews:@[
        [NSButton buttonWithTitle:@"Permissions / Refresh" target:self action:@selector(requestPermissions:)],
        _startButton,
        [NSButton buttonWithTitle:@"Restore" target:self action:@selector(restore:)],
        [NSButton buttonWithTitle:@"Export metadata…" target:self action:@selector(exportLog:)]]];
    NSStackView *stack = [NSStackView stackViewWithViews:@[instructions, _picker, _keyMode, actions, _status]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_window.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:_window.contentView.leadingAnchor constant:22],
        [stack.trailingAnchor constraintEqualToAnchor:_window.contentView.trailingAnchor constant:-22],
        [stack.topAnchor constraintEqualToAnchor:_window.contentView.topAnchor constant:22],
        [_picker.widthAnchor constraintEqualToAnchor:stack.widthAnchor],
        [instructions.widthAnchor constraintEqualToAnchor:stack.widthAnchor],
        [_status.widthAnchor constraintEqualToAnchor:stack.widthAnchor]]];
    [self refresh:nil];
    [_window center];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activate];
}
- (BOOL)permissions {
    BOOL ax = AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES});
    BOOL screen = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess();
    if (!ax || !screen)
        _status.stringValue = @"Allow Accessibility and Screen Recording in System Settings, then relaunch and refresh.";
    return ax && screen;
}
- (void)requestPermissions:(id)sender {
    if ([self permissions]) {
        [self refresh:nil];
        _status.stringValue = _display ? @"Workspace running." : @"Choose a disposable or non-sensitive window.";
    }
}
- (void)refresh:(id)sender {
    if (_display) return;
    NSMutableArray *rows = [NSMutableArray array];
    [_picker removeAllItems];
    for (NSDictionary *row in WindowRows(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID)) {
        pid_t pid = [row[(__bridge NSString *)kCGWindowOwnerPID] intValue];
        NSString *title = row[(__bridge NSString *)kCGWindowName];
        if (pid <= 1 || pid == getpid() || !title.length ||
            ![row[(__bridge NSString *)kCGWindowLayer] isEqual:@0]) continue;
        [rows addObject:row];
        [_picker addItemWithTitle:[NSString stringWithFormat:@"%@ — %@ (#%@)",
            row[(__bridge NSString *)kCGWindowOwnerName], title, row[(__bridge NSString *)kCGWindowNumber]]];
    }
    _candidates = rows;
    _startButton.enabled = rows.count > 0;
}
- (void)start:(id)sender {
    NSInteger selected = _picker.indexOfSelectedItem;
    if (_display || selected < 0 || (NSUInteger)selected >= _candidates.count) return;
    if (![self permissions]) return;
    NSDictionary *selectedRow = _candidates[selected];
    CGWindowID wid = [selectedRow[(__bridge NSString *)kCGWindowNumber] unsignedIntValue];
    NSDictionary *actual = Origin(wid);
    if (![actual[(__bridge NSString *)kCGWindowOwnerPID] isEqual:selectedRow[(__bridge NSString *)kCGWindowOwnerPID]]) {
        _status.stringValue = @"The selected window closed. Refresh and select again.";
        return;
    }
    _origin = wid;
    _display = CreateWorkspaceDisplay();
    if (!_display) {
        _status.stringValue = @"macOS did not create a virtual display.";
        return;
    }
    _startButton.enabled = NO;
    _status.stringValue = @"Waiting for the extended display…";
    [self completeStart:++_epoch tries:20 before:actual[(__bridge NSString *)kCGWindowBounds]];
}
- (void)completeStart:(NSUInteger)epoch tries:(NSUInteger)tries before:(NSDictionary *)bounds {
    if (epoch != _epoch) return;
    CGDirectDisplayID did = WorkspaceDisplayID(_display);
    NSScreen *screen = WorkspaceScreen(did);
    if (!screen && tries) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self completeStart:epoch tries:tries - 1 before:bounds];
        });
        return;
    }
    NSDictionary *origin = Origin(_origin);
    if (!screen || ![origin[(__bridge NSString *)kCGWindowBounds] isEqual:bounds] ||
        !(_proxy = _openProxy(_origin, screen, _keyMode.state == NSControlStateValueOn))) {
        [self restore:nil];
        _status.stringValue = @"Could not open a verified proxy on the extended display; no origin move was requested.";
        return;
    }
    _status.stringValue = @"Workspace running. Return to your work window, then ask Skydive to operate the proxy.";
    [_window orderBack:nil];
    [self emit:@"workspace-start" details:@{@"display": @(did), @"window": @(_origin),
        @"keyboardFocusAllowed": @(_keyMode.state == NSControlStateValueOn)}];
    _timer = [NSTimer timerWithTimeInterval:.10 target:self selector:@selector(sample:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)sample:(NSTimer *)timer {
    if (!_proxy) return;
    if (!WorkspaceScreen(WorkspaceDisplayID(_display)) || !Origin(_origin)) {
        [self emit:@"workspace-target-lost" details:@{}];
        [self restore:nil];
        _status.stringValue = @"Target window or extended display disappeared. The workspace was closed.";
        return;
    }
    NSDictionary *next = Snapshot(_origin);
    pid_t front = [next[@"front"] intValue];
    id focused = FocusedWindow(front);
    CGEventRef event = CGEventCreate(NULL);
    CGPoint now = event ? CGEventGetLocation(event) : _pointer;
    if (event) CFRelease(event);
    BOOL changed = _baseline && ![_baseline isEqual:next];
    BOOL focusWindow = _baseline && _focused != focused && ![_focused isEqual:focused];
    BOOL recent = _lastInput && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - _lastInput < NSEC_PER_SEC / 3;
    BOOL cursor = _baseline && recent && !_cursorReported && !CGPointEqualToPoint(now, _pointer);
    if (changed || focusWindow || cursor)
        [self emit:@"interference-sample" details:@{@"frontChanged": @(![_baseline[@"front"] isEqual:next[@"front"]]),
            @"windowOrderChanged": @(![_baseline[@"order"] isEqual:next[@"order"]]),
            @"focusedWindowChanged": @(focusWindow), @"cursorMoved": @(cursor), @"nearProxyInput": @(recent)}];
    _cursorReported |= cursor;
    _baseline = next;
    _focused = focused;
    _pointer = now;
}
- (void)restore:(id)sender {
    ++_epoch;
    [_timer invalidate];
    _timer = nil;
    [_proxy close];
    _proxy = nil;
    CGDirectDisplayID did = WorkspaceDisplayID(_display);
    CGWindowID wid = _origin;
    NSDictionary *origin = Origin(wid);
    NSUInteger epoch = _epoch;
    BOOL explicit = sender != nil;
    _display = nil;
    _origin = 0;
    _baseline = nil;
    _focused = nil;
    _lastInput = 0;
    _cursorReported = NO;
    if (did) {
        [self emit:@"workspace-restore" details:@{@"display": @(did)}];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            NSString *bounds = (__bridge NSString *)kCGWindowBounds;
            BOOL released = !CGDisplayIsOnline(did);
            BOOL unchanged = [origin[bounds] isEqual:Origin(wid)[bounds]];
            BOOL requested = !unchanged && released && explicit && epoch == self.epoch && RestoreOrigin(wid, origin);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                BOOL restored = [origin[bounds] isEqual:Origin(wid)[bounds]];
                [self emit:@"workspace-restored" details:@{@"displayReleased": @(released),
                    @"originGeometryUnchanged": @(unchanged), @"originGeometryRestored": @(restored),
                    @"repairAccepted": @(requested)}];
                if (epoch == self.epoch && explicit)
                    self.status.stringValue = !released ? @"Workspace closed, but macOS still reports the display online." :
                        restored ? @"Workspace restored." :
                        @"Workspace closed, but macOS changed the original window geometry. Check its position.";
            });
        });
    }
    [self refresh:nil];
    _status.stringValue = did ? @"Workspace closed. Checking the extended display and original window…" :
        @"No workspace is open.";
}
- (void)exportLog:(id)sender {
    NSSavePanel *save = [NSSavePanel savePanel];
    save.nameFieldStringValue = @"parachute-results.json";
    [save beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK) return;
        NSError *error = nil;
        NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"schema": @1, @"dropped": @(self.discarded),
            @"events": self.events} options:NSJSONWritingPrettyPrinted error:&error];
        BOOL saved = [data writeToURL:save.URL options:NSDataWritingAtomic error:&error];
        self.status.stringValue = saved ? @"Metadata exported." : @"Could not export metadata.";
    }];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
- (void)windowWillClose:(NSNotification *)notification { [self restore:nil]; }
- (void)applicationWillTerminate:(NSNotification *)notification { [self restore:nil]; }
@end

int RunWorkspace(id<WorkspaceProxy> (^openProxy)(CGWindowID, NSScreen *, BOOL)) {
    Active = [Workspace new];
    Active.openProxy = openProxy;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSApp.delegate = Active;
    [NSApp run];
    Active = nil;
    return 0;
}
