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

@interface Fixture : NSObject <NSApplicationDelegate, NSTextViewDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSWindow *child;
@property(nonatomic, strong) NSTextView *text;
@property(nonatomic) BOOL human;
@property(nonatomic) BOOL foreground;
@property(nonatomic) NSInteger display;
@end
@implementation Fixture
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *item in NSScreen.screens)
        if ([item.deviceDescription[@"NSScreenNumber"] integerValue] == self.display) screen = item;
    if (!screen || (self.display && [screen.deviceDescription[@"NSScreenNumber"] integerValue] != self.display)) exit(3);
    NSRect area = screen.visibleFrame;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(70, 80, 540, 320)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    [self.window setFrameOrigin:NSMakePoint(NSMinX(area)+70, NSMinY(area)+80)];
    self.window.title = self.human ? @"Parachute Workspace Human Fixture" : @"Parachute Workspace Agent Fixture";
    self.text = [[NSTextView alloc] initWithFrame:NSMakeRect(20, 20, 500, 55)];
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
}
- (void)textDidChange:(NSNotification *)notification {
    NSString *s = self.text.string;
    NSString *expected = self.human ? [@"" stringByPaddingToLength:48 withString:@"123456" startingAtIndex:0] : @"agent";
    Row(@"text", @{@"length": @(s.length), @"prefix": @([expected hasPrefix:s]), @"marked": @(self.text.hasMarkedText)});
}
- (void)undoStroke:(id)sender { Row(@"undo", @{}); }
- (void)newWindow:(id)sender {
    NSRect f = self.window.frame;
    self.child = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 80, 280, 140)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    [self.child setFrameOrigin:NSMakePoint(NSMinX(f)+80, NSMinY(f)+80)];
    self.child.title = @"Parachute Workspace Child Fixture";
    [self.child makeKeyAndOrderFront:nil];
    Row(@"new", @{@"wid": @(self.child.windowNumber),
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
        if (argc != 3 || (strcmp(argv[1], "human") && strcmp(argv[1], "agent") &&
                          strcmp(argv[1], "agent-front"))) return 2;
        [TestApp sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        Fixture *fixture = [Fixture new];
        fixture.human = !strcmp(argv[1], "human");
        fixture.foreground = strcmp(argv[1], "agent") != 0;
        fixture.display = atoi(argv[2]);
        NSApp.delegate = fixture;
        [NSApp run];
    }
}
