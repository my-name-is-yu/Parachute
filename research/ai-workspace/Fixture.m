#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>

static void Row(NSString *kind, NSDictionary *fields) {
    NSMutableDictionary *row = [fields mutableCopy];
    row[@"kind"] = kind;
    row[@"t"] = @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
    NSData *data = [NSJSONSerialization dataWithJSONObject:row options:0 error:NULL];
    fwrite(data.bytes, 1, data.length, stdout);
    puts("");
    fflush(stdout);
}

@interface Canvas : NSView
@property(nonatomic, strong) NSBezierPath *stroke;
@property(nonatomic) BOOL down;
@property(nonatomic) NSUInteger segments;
@end
@implementation Canvas
- (void)drawRect:(NSRect)rect {
    [NSColor.systemBlueColor setFill];
    NSRectFill(rect);
    [NSColor.whiteColor setStroke];
    [self.stroke stroke];
}
- (void)mouseDown:(NSEvent *)event {
    self.down = YES;
    self.segments = 0;
    self.stroke = [NSBezierPath bezierPath];
    self.stroke.lineWidth = 5;
    [self.stroke moveToPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    Row(@"down", @{@"clicks": @(event.clickCount)});
}
- (void)mouseDragged:(NSEvent *)event {
    if (!self.down) return;
    [self.stroke lineToPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    self.segments++;
    self.needsDisplay = YES;
}
- (void)mouseUp:(NSEvent *)event {
    if (self.down) Row(@"stroke", @{@"segments": @(self.segments)});
    self.down = NO;
}
- (void)rightMouseDown:(NSEvent *)event { Row(@"right", @{}); }
- (void)scrollWheel:(NSEvent *)event {
    if (!event.scrollingDeltaY) return;
    self.stroke = nil;
    self.needsDisplay = YES;
    Row(@"scroll", @{@"cleared": @YES});
}
@end

@interface TestApp : NSApplication
@end
@implementation TestApp
- (void)sendEvent:(NSEvent *)event {
    Row(@"dispatch", @{@"type": @(event.type), @"window": @(event.windowNumber),
        @"active": @(self.isActive), @"key": @(self.keyWindow.windowNumber)});
    [super sendEvent:event];
}
@end

static void RouteWindowEvent(NSWindow *window, NSEvent *event) {
    if (event.type == NSEventTypeKeyDown)
        Row(@"route-window", @{@"wid":@(window.windowNumber), @"eventWindow":@(event.windowNumber),
            @"key":@(window.isKeyWindow), @"code":@(event.keyCode)});
    if (event.type == NSEventTypeApplicationDefined || event.type == NSEventTypeSystemDefined)
        Row(@"route-other", @{@"wid":@(window.windowNumber), @"eventWindow":@(event.windowNumber),
            @"type":@(event.type), @"key":@(window.isKeyWindow)});
}

@interface RouteWindow : NSWindow
@end
@implementation RouteWindow
- (void)sendEvent:(NSEvent *)event {
    RouteWindowEvent(self,event);
    [super sendEvent:event];
}
@end

@interface RoutePanel : NSPanel
@end
@implementation RoutePanel
- (void)sendEvent:(NSEvent *)event {
    RouteWindowEvent(self,event);
    [super sendEvent:event];
}
@end

@interface RouteText : NSTextView
@property(nonatomic, copy) NSString *role;
@end
@implementation RouteText
- (void)keyDown:(NSEvent *)event {
    Row(@"route-key",@{@"role":self.role,@"window":@(event.windowNumber),@"code":@(event.keyCode)});
    [super keyDown:event];
}
@end

@interface Fixture : NSObject <NSApplicationDelegate, NSTextViewDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSWindow *child;
@property(nonatomic, strong) NSTextView *text;
@property(nonatomic) BOOL human;
@property(nonatomic) BOOL foreground;
@property(nonatomic) NSInteger display;
@property(nonatomic) BOOL imeClient;
@property(nonatomic, copy) NSString *probe;
@end
@implementation Fixture
- (void)probeIME:(NSTimer *)timer {
    (void)timer;
    NSTextInputContext *context = self.text.inputContext;
    NSString *old = context.selectedKeyboardInputSource ?: @"";
    NSString *alternate = [old isEqual:@"com.apple.keylayout.ABC"]
        ? @"com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese" : @"com.apple.keylayout.ABC";
    BOOL available = [context.keyboardInputSources containsObject:alternate];
    if (available) context.selectedKeyboardInputSource = alternate;
    NSString *selected = context.selectedKeyboardInputSource ?: @"";
    TISInputSourceRef current = TISCopyCurrentKeyboardInputSource();
    NSString *global = [(__bridge NSString *)TISGetInputSourceProperty(current,kTISPropertyInputSourceID) copy] ?: @"";
    CFRelease(current);
    if (available && old.length && ![old isEqual:selected]) context.selectedKeyboardInputSource = old;
    id<NSTextInputClient> client = self.text;
    [client setMarkedText:@"か" selectedRange:NSMakeRange(1,0) replacementRange:NSMakeRange(NSNotFound,0)];
    Row(@"client-marked", @{@"marked": @(client.hasMarkedText), @"length": @(client.markedRange.length),
        @"appActive": @(NSApp.isActive), @"sourceAvailable": @(available), @"before": old,
        @"requested": alternate, @"selected": selected, @"global": global});
    [client insertText:@"か" replacementRange:NSMakeRange(NSNotFound,0)];
    Row(@"client-confirmed", @{@"marked": @(client.hasMarkedText), @"exact": @([self.text.string isEqual:@"か"])});
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSScreen *screen = nil;
    CGDirectDisplayID displayID = self.display ? (CGDirectDisplayID)self.display : CGMainDisplayID();
    for (NSScreen *item in NSScreen.screens)
        if ([item.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == displayID) screen = item;
    if (!screen) exit(3);
    NSRect area = screen.visibleFrame;
    BOOL routing = [self.probe hasPrefix:@"key-routing"];
    self.window = [routing ? [RouteWindow alloc] : [NSWindow alloc] initWithContentRect:NSMakeRect(70, 80, 540, 320)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    [self.window setFrameOrigin:NSMakePoint(NSMinX(area)+70, NSMinY(area)+80)];
    self.window.title = self.human ? @"Parachute Workspace Human Fixture" : @"Parachute Workspace Agent Fixture";
    if (routing) {
        RouteText *a=[[RouteText alloc] initWithFrame:NSMakeRect(20,20,500,55)];
        a.role=@"A";
        self.text=a;
    } else self.text = [[NSTextView alloc] initWithFrame:NSMakeRect(20, 20, 500, 55)];
    self.text.delegate = self;
    [self.window.contentView addSubview:self.text];
    if (!self.human) {
        Canvas *canvas = [[Canvas alloc] initWithFrame:NSMakeRect(20, 95, 500, 200)];
        [self.window.contentView addSubview:canvas];
    }
    NSMenu *menu = [NSMenu new];
    NSMenuItem *top = [NSMenuItem new];
    [menu addItem:top];
    top.submenu = [[NSMenu alloc] initWithTitle:@"Fixture"];
    for (NSArray *spec in @[@[@"New", @"n", @"newWindow:"], @[@"Save", @"s", @"save:"], @[@"Undo", @"z", @"undoStroke:"]]) {
        NSMenuItem *item = [top.submenu addItemWithTitle:spec[0] action:NSSelectorFromString(spec[2]) keyEquivalent:spec[1]];
        item.target = self;
    }
    NSApp.mainMenu = menu;
    [self.window makeFirstResponder:self.text];
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification,
                             NSWindowDidMoveNotification, NSWindowDidResizeNotification])
        [nc addObserverForName:name object:self.window queue:nil usingBlock:^(NSNotification *note) {
            Row(note.name, @{});
        }];
    if (self.foreground) {
        ProcessSerialNumber selfProcess = {0, kCurrentProcess};
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        SetFrontProcess(&selfProcess);
#pragma clang diagnostic pop
        [NSApp activate];
        [self.window makeKeyAndOrderFront:nil];
    } else {
        [self.window orderFrontRegardless];
    }
    Row(@"ready", @{@"pid": @(getpid()), @"wid": @(self.window.windowNumber),
        @"display": self.window.screen.deviceDescription[@"NSScreenNumber"] ?: @0});
    if (self.imeClient) [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(probeIME:) userInfo:nil repeats:NO];
    if (routing) {
        BOOL panel = [self.probe isEqual:@"key-routing-panel"];
        self.child=[panel ? [RoutePanel alloc] : [RouteWindow alloc] initWithContentRect:NSMakeRect(NSMinX(area)+650,NSMinY(area)+80,280,140)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        if (panel) ((NSPanel *)self.child).becomesKeyOnlyIfNeeded=YES;
        self.child.title=@"Parachute Route B";
        for (NSString *name in @[NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification])
            [nc addObserverForName:name object:self.child queue:nil usingBlock:^(NSNotification *note) {
                Row(note.name,@{@"role":@"B"});
            }];
        RouteText *b=[[RouteText alloc] initWithFrame:NSMakeRect(10,10,250,70)];
        b.role=@"B";
        [self.child.contentView addSubview:b];
        [self.child makeFirstResponder:b];
        Canvas *canvas=[[Canvas alloc] initWithFrame:NSMakeRect(10,80,250,55)];
        [self.child.contentView addSubview:canvas];
        [self.child orderFrontRegardless];
        Row(@"route-ready",@{@"wid":@(self.child.windowNumber),@"key":@(NSApp.keyWindow.windowNumber)});
        [NSTimer scheduledTimerWithTimeInterval:.3 repeats:NO block:^(NSTimer *timer) {
            if ([self.probe isEqual:@"key-routing-other"]) {
                for (NSNumber *type in @[@(NSEventTypeApplicationDefined), @(NSEventTypeSystemDefined)]) {
                    NSEvent *event=[NSEvent otherEventWithType:type.unsignedIntegerValue location:NSZeroPoint
                        modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:self.child.windowNumber
                        context:nil subtype:0 data1:0 data2:0];
                    [NSApp postEvent:event atStart:NO];
                }
                return;
            }
            NSEvent *event=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
                timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:self.child.windowNumber
                context:nil characters:@"x" charactersIgnoringModifiers:@"x" isARepeat:NO keyCode:kVK_ANSI_X];
            [NSApp postEvent:event atStart:NO];
            if ([self.probe isEqual:@"key-routing-direct"]) [self.child sendEvent:event];
        }];
    } else if (self.probe) [NSTimer scheduledTimerWithTimeInterval:self.human ? .75 : 1.5 repeats:NO block:^(NSTimer *timer) {
        if ([self.probe hasPrefix:@"yield:"]) {
            pid_t pid=(pid_t)[[self.probe substringFromIndex:6] intValue];
            NSRunningApplication *target=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            if (target) {
                [NSApp yieldActivationToApplication:target];
                Row(@"yield",@{@"pid":@(pid)});
            }
        } else if (![self.probe isEqual:@"ignore-routed"]) [self newWindow:nil];
    }];
}
- (void)textDidChange:(NSNotification *)notification {
    NSString *s = self.text.string;
    NSString *expected = self.human ? [@"" stringByPaddingToLength:48 withString:@"123456" startingAtIndex:0] : @"agent";
    Row(@"text", @{@"length": @(s.length), @"prefix": @([expected hasPrefix:s]), @"marked": @(self.text.hasMarkedText)});
}
- (void)undoStroke:(id)sender { Row(@"undo", @{}); }
- (void)newWindow:(id)sender {
    Row(@"new-start", @{@"active": @(NSApp.isActive)});
    NSRect f = self.window.frame;
    self.child = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 80, 280, 140)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    [self.child setFrameOrigin:NSMakePoint(NSMinX(f)+80, NSMinY(f)+80)];
    self.child.title = @"Parachute Workspace Child Fixture";
    if ([self.probe isEqual:@"activate"]) [NSApp activate];
    if ([@[@"ignore", @"ignore-routed"] containsObject:self.probe ?: @""]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [NSApp activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
    }
    if ([self.probe isEqual:@"order"]) [self.child orderFrontRegardless];
    else [self.child makeKeyAndOrderFront:nil];
    Row(@"new", @{@"wid": @(self.child.windowNumber),
        @"active": @(NSApp.isActive), @"key": @(self.child.isKeyWindow),
        @"display": self.child.screen.deviceDescription[@"NSScreenNumber"] ?: @0});
}
- (void)save:(id)sender {
    NSSavePanel *panel = [NSSavePanel savePanel];
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        Row(@"sheet-dismiss", @{@"cancelled": @(response == NSModalResponseCancel)});
    }];
    Row(@"sheet", @{@"wid": @(self.window.attachedSheet.windowNumber)});
}
@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        if ((argc != 3 && argc != 4) || (strcmp(argv[1], "human") && strcmp(argv[1], "agent") &&
                          strcmp(argv[1], "agent-front") && strcmp(argv[1], "ime-client"))) return 2;
        [TestApp sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        Fixture *fixture = [Fixture new];
        fixture.human = !strcmp(argv[1], "human");
        fixture.imeClient = !strcmp(argv[1], "ime-client");
        fixture.foreground = strcmp(argv[1], "agent") != 0 && !fixture.imeClient;
        fixture.display = atoi(argv[2]);
        if (argc==4) fixture.probe = @(argv[3]);
        NSApp.delegate = fixture;
        [NSApp run];
    }
}
