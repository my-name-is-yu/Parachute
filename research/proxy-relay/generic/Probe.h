static id ProbeFind(id item, NSString *role, NSString *label, NSUInteger depth, NSUInteger *budget) {
    if (!depth || !*budget) return nil;
    --*budget;
    if ([Read(Ref(item), @"AXRole") isEqual:role] && (!label.length ||
        [Read(Ref(item), @"AXTitle") isEqual:label] || [Read(Ref(item), @"AXDescription") isEqual:label] ||
        [Read(Ref(item), @"AXIdentifier") isEqual:label])) return item;
    for (id child in Children(Ref(item))) {
        if (!AXElement(child)) continue;
        id hit = ProbeFind(child, role, label, depth - 1, budget);
        if (hit) return hit;
    }
    return nil;
}

static BOOL HasWebArea(Mirror *mirror) {
    NSUInteger budget = 384;
    return [mirror valid] && ProbeFind(mirror.origin, @"AXWebArea", @"", 24, &budget) != nil;
}

static void RequestWebArea(Mirror *mirror, NSString *method) {
    if (![[NSRunningApplication runningApplicationWithProcessIdentifier:mirror.pid].bundleIdentifier
           isEqual:@"com.google.Chrome"]) return;
    BOOL before = HasWebArea(mirror);
    NSString *name = [@{@"manual": @"AXManualAccessibility", @"enhanced": @"AXEnhancedUserInterface"} objectForKey:method];
    AXError status = before || !name ? kAXErrorSuccess :
        AXUIElementSetAttributeValue(Ref(mirror.app), (__bridge CFStringRef)name, kCFBooleanTrue);
    NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
    Log(@"runtime-ax-request", @{@"method": method, @"before": @(before), @"status": @(status),
                                  @"readback": name ? Read(Ref(mirror.app), name) ?: NSNull.null : NSNull.null});
    __block BOOL available = before;
    [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
        NSTimeInterval elapsed = NSProcessInfo.processInfo.systemUptime - start;
        BOOL current = HasWebArea(mirror);
        if (current != available || elapsed >= 5) {
            Log(@"runtime-ax-web", @{@"method": method, @"available": @(current), @"elapsedMs": @(elapsed * 1000),
                                     @"final": @(elapsed >= 5)});
        }
        available = current;
        if (elapsed >= 5 || mirror.stopped) [timer invalidate];
    }];
}

static NSArray *DisplayState(void) {
    NSMutableArray *result = [NSMutableArray array];
    for (NSScreen *screen in NSScreen.screens) {
        CGDirectDisplayID did = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        CGRect bounds = CGDisplayBounds(did);
        [result addObject:@{@"id": @(did), @"main": @(CGDisplayIsMain(did)), @"mirrored": @(CGDisplayIsInMirrorSet(did)),
            @"bounds": @[@(bounds.origin.x), @(bounds.origin.y), @(bounds.size.width), @(bounds.size.height)],
            @"pixels": @[@(CGDisplayPixelsWide(did)), @(CGDisplayPixelsHigh(did))]}];
    }
    return result;
}

static int HoldWorkspaceDisplay(BOOL large) {
    NSApplication *app = NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [app finishLaunching];
    Log(@"display-before", @{@"screens": DisplayState(), @"separateSpaces": @(NSScreen.screensHaveSeparateSpaces)});
    id display __attribute__((objc_precise_lifetime)) = large
        ? CreateSizedWorkspaceDisplay(3840, 2160) : CreateWorkspaceDisplay();
    CGDirectDisplayID did = display ? WorkspaceDisplayID(display) : 0;
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (did && !WorkspaceScreen(did) && deadline.timeIntervalSinceNow > 0) {
        NSEvent *event = [app nextEventMatchingMask:NSEventMaskAny
            untilDate:[NSDate dateWithTimeIntervalSinceNow:0.05] inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [app sendEvent:event];
    }
    if (!WorkspaceScreen(did)) {
        Log(@"display-unavailable", @{@"display": @(did), @"screens": DisplayState()});
        return 3;
    }
    Log(@"display-ready", @{@"display": @(did), @"screens": DisplayState(), @"front": @(Front())});
    [app run];
    return 0;
}

static int ProbePoint(CGWindowID wid, NSString *role, NSString *label) {
    NSDictionary *window = Window(wid);
    NSRect source = WindowBounds(window);
    pid_t pid = [window[@"kCGWindowOwnerPID"] intValue];
    if (pid <= 1 || NSIsEmptyRect(source) || !AXIsProcessTrusted()) return 2;
    id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    AXUIElementSetMessagingTimeout(Ref(app), 0.15);
    id root = nil;
    for (id item in Read(Ref(app), @"AXWindows")) {
        if (!NSEqualRects(source, Bounds(Ref(item)))) continue;
        if (root) return 3;
        root = item;
    }
    NSUInteger budget = 384;
    id hit = root ? ProbeFind(root, role, label, 24, &budget) : nil;
    NSRect rect = Bounds(Ref(hit));
    if (!hit || NSIsEmptyRect(rect)) return 4;
    Log(@"probe-point", @{@"point": @[@(NSMidX(rect)), @(NSMidY(rect))],
                         @"fraction": @[@((NSMidX(rect) - NSMinX(source)) / NSWidth(source)),
                                        @((NSMidY(rect) - NSMinY(source)) / NSHeight(source))]});
    return 0;
}

@interface NativeProbe : NSObject
@property(nonatomic, strong) NSWindow *window;
- (void)action:(NSControl *)sender;
@end

@implementation NativeProbe
- (void)action:(NSControl *)sender {
    Log(@"native-action", @{@"control": sender.identifier ?: @""});
}
@end

static int RunNativeProbe(void) {
    NSApplication *app = NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NativeProbe *probe __attribute__((objc_precise_lifetime)) = [NativeProbe new];
    probe.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(810, 530, 520, 440)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    probe.window.title = @"Parachute Native Relay Fixture";
    probe.window.hidesOnDeactivate = NO;
    NSArray<NSControl *> *controls = @[
        [NSButton buttonWithTitle:@"Native save" target:probe action:@selector(action:)],
        [NSButton buttonWithTitle:@"Native review" target:probe action:@selector(action:)],
        [NSButton checkboxWithTitle:@"Native checkbox" target:probe action:@selector(action:)],
        [NSSlider sliderWithValue:50 minValue:0 maxValue:100 target:probe action:@selector(action:)],
        [NSTextField textFieldWithString:@"native draft"]
    ];
    NSArray *labels = @[@"Native save", @"Native review", @"Native checkbox", @"Native slider", @"Native text"];
    for (NSUInteger i = 0; i < controls.count; i++) {
        NSControl *control = controls[i];
        control.frame = NSMakeRect(35, 365 - 69 * i, 240, 34);
        control.identifier = labels[i];
        if (![control isKindOfClass:NSButton.class]) [control setAccessibilityLabel:labels[i]];
        [probe.window.contentView addSubview:control];
    }
    NSButton *checkbox = (NSButton *)controls[2];
    NSSlider *slider = (NSSlider *)controls[3];
    NSTextField *field = (NSTextField *)controls[4];
    __block NSArray *old = nil;
    [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
        NSArray *state = @[@(checkbox.state), @(slider.doubleValue), field.stringValue ?: @""];
        if (![state isEqual:old]) Log(@"native-state", @{@"values": state});
        old = state;
    }];
    [probe.window orderFrontRegardless];
    Log(@"native-ready", @{@"wid": @(probe.window.windowNumber)});
    [app run];
    return 0;
}
