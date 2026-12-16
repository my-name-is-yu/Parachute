#import <AppKit/AppKit.h>
#import <IOKit/hid/IOHIDKeys.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
#import <IOKit/hidsystem/IOHIDUserDevice.h>
#import <dlfcn.h>
#include <initializer_list>

static void Print(NSDictionary *row) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:nil];
    puts([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);
    fflush(stdout);
}
static NSArray *PointValues(CGPoint point) { return @[@(point.x), @(point.y)]; }
static CGPoint SystemPoint() {
    CGEventRef event = CGEventCreate(NULL);
    CGPoint point = CGEventGetLocation(event);
    CFRelease(event);
    return point;
}
static void Pump(double duration) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:duration];
    while (end.timeIntervalSinceNow > 0) {
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:end inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
    }
}

static void Inventory() {
    void *sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
    void *hid = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    NSMutableDictionary *symbols = [NSMutableDictionary dictionary];
    for (NSString *name in @[@"SLEventPost", @"SLSEventPost", @"SLEventPostToPid", @"SLEventPostToPSN",
        @"SLEventPostToConnection", @"SLEventPostToWindow", @"SLSGetWindowOwner", @"SLSGetConnectionProperty",
        @"SLSSetConnectionProperty", @"SLSSetCursorPosition", @"SLSSetCursorPositionForConnection",
        @"SLSSetMouseCursorAssociation", @"SLSSetMouseCapture", @"SLSGetMouseCapture",
        @"SLSCopyCurrentCursor", @"CGSCopyCurrentCursor", @"SLSCurrentCursorSeed", @"CGSCurrentCursorSeed"]) {
        symbols[name] = @(sky && dlsym(sky, name.UTF8String));
    }
    for (NSString *name in @[@"IOHIDEventSystemClientCreateWithType", @"IOHIDEventSystemClientRegisterEventCallback",
        @"IOHIDEventSystemClientRegisterEventFilterCallback", @"IOHIDEventSystemClientScheduleWithRunLoop"]) {
        symbols[name] = @(hid && dlsym(hid, name.UTF8String));
    }
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    NSArray *services = client ? CFBridgingRelease(IOHIDEventSystemClientCopyServices(client)) : nil;
    NSUInteger pointers = 0;
    for (id service in services) {
        if (IOHIDServiceClientConformsTo((__bridge IOHIDServiceClientRef)service, 1, 1) ||
            IOHIDServiceClientConformsTo((__bridge IOHIDServiceClientRef)service, 1, 2)) pointers++;
    }
    if (client) CFRelease(client);
    const uint8_t descriptor[] = {0x05,0x01,0x09,0x02,0xa1,0x01,0x09,0x01,0xa1,0x00,
        0x05,0x09,0x19,0x01,0x29,0x03,0x15,0x00,0x25,0x01,0x95,0x03,0x75,0x01,0x81,0x02,
        0x95,0x01,0x75,0x05,0x81,0x01,0x05,0x01,0x09,0x30,0x09,0x31,0x15,0x81,0x25,0x7f,
        0x75,0x08,0x95,0x02,0x81,0x06,0xc0,0xc0};
    NSDictionary *properties = @{
        @kIOHIDReportDescriptorKey:[NSData dataWithBytes:descriptor length:sizeof(descriptor)],
        @kIOHIDProductKey:@"Parachute inert synthetic pointer"
    };
    IOHIDUserDeviceRef device = IOHIDUserDeviceCreateWithProperties(kCFAllocatorDefault,
        (__bridge CFDictionaryRef)properties, kIOHIDOptionsTypeNone);
    Print(@{@"kind":@"inventory", @"symbols":symbols, @"services":@(services.count), @"pointerServices":@(pointers),
        @"virtualHidCreated":@(device != NULL), @"hidReportsSent":@0});
    if (device) CFRelease(device);
    if (hid) dlclose(hid);
    if (sky) dlclose(sky);
}

@interface LocalSurface : NSView
@property NSMutableArray *events;
@end
@implementation LocalSurface
- (void)record:(NSString *)kind event:(NSEvent *)event {
    [self.events addObject:@{@"kind":kind, @"local":PointValues(event.locationInWindow), @"system":PointValues(SystemPoint()),
        @"globalButtons":@(NSEvent.pressedMouseButtons)}];
}
- (void)mouseEntered:(NSEvent *)event { [self record:@"enter" event:event]; }
- (void)mouseMoved:(NSEvent *)event { [self record:@"move" event:event]; }
- (void)mouseDown:(NSEvent *)event { [self record:@"down" event:event]; }
- (void)mouseDragged:(NSEvent *)event { [self record:@"drag" event:event]; }
- (void)mouseUp:(NSEvent *)event { [self record:@"up" event:event]; }
- (void)mouseExited:(NSEvent *)event { [self record:@"exit" event:event]; }
@end

static int Local(CGDirectDisplayID did) {
    CGPoint original = SystemPoint();
    CGDirectDisplayID physical = CGMainDisplayID();
    CGRect main = CGDisplayBounds(physical), other = CGDisplayBounds(did);
    if (!CGRectContainsPoint(main, original) || !CGDisplayIsActive(did) || did == physical ||
        CGDisplayIsInMirrorSet(did) || NSEvent.pressedMouseButtons) return 3;
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    [app finishLaunching];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(135, 405, 350, 220)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.title = @"Parachute owned in-process fixture";
    window.acceptsMouseMovedEvents = YES;
    LocalSurface *surface = [[LocalSurface alloc] initWithFrame:window.contentView.bounds];
    surface.events = [NSMutableArray array];
    window.contentView = surface;
    NSTrackingRectTag tracking = [surface addTrackingRect:surface.bounds owner:surface userData:NULL assumeInside:NO];
    [window makeKeyAndOrderFront:nil];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [app activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
    for (int i = 0; i < 15 && !app.active; ++i) Pump(0.1);
    Print(@{@"kind":@"local-setup", @"active":@(app.active), @"key":@(window.keyWindow), @"tracking":@(tracking)});
    if (!app.active || !window.keyWindow) return 4;
    BOOL (*visible)() = reinterpret_cast<decltype(visible)>(dlsym(RTLD_DEFAULT, "CGCursorIsVisible"));
    CGPoint virtualPoint = CGPointMake(CGRectGetMidX(other), CGRectGetMidY(other));
    CGError warp = CGWarpMouseCursorPosition(virtualPoint);
    Pump(0.1);
    if (warp || !CGRectContainsPoint(other, SystemPoint())) {
        Print(@{@"kind":@"warp-rejected", @"status":@(warp), @"system":PointValues(SystemPoint())});
        if (!warp) CGWarpMouseCursorPosition(original);
        return 4;
    }
    int visibleAtStart = visible ? visible() : -1;
    CGError hidden = CGDisplayHideCursor(physical);
    int visibleOnVirtualWhileHidden = visible ? visible() : -1;
    CGError shown = hidden == kCGErrorSuccess ? CGDisplayShowCursor(physical) : kCGErrorSuccess;
    int visibleAfterShow = visible ? visible() : -1;
    CGError dissociated = app.active ? CGAssociateMouseAndMouseCursorPosition(false) : kCGErrorInvalidOperation;
    CGPoint dissociatedPoint = SystemPoint();
    CGError reassociated = dissociated == kCGErrorSuccess ? CGAssociateMouseAndMouseCursorPosition(true) : kCGErrorSuccess;
    Print(@{@"kind":@"display-cursors", @"warp":@(warp), @"physicalHide":@(hidden), @"physicalShow":@(shown),
        @"virtualSystem":PointValues(virtualPoint), @"cursorVisibleBefore":@(visibleAtStart),
        @"cursorVisibleWithPhysicalHide":@(visibleOnVirtualWhileHidden), @"cursorVisibleAfterShow":@(visibleAfterShow),
        @"disassociate":@(dissociated), @"reassociate":@(reassociated),
        @"systemDuringDisassociation":PointValues(dissociatedPoint)});
    CGPoint local = CGPointMake(83, 90);
    for (BOOL viaApp : {NO, YES}) {
        [surface.events removeAllObjects];
        for (NSEventType type : {NSEventTypeMouseEntered, NSEventTypeMouseMoved, NSEventTypeLeftMouseDown,
                                 NSEventTypeLeftMouseDragged, NSEventTypeLeftMouseUp, NSEventTypeMouseExited}) {
            CGPoint location = type == NSEventTypeLeftMouseDragged || type == NSEventTypeLeftMouseUp
                ? CGPointMake(local.x + 65, local.y + 24) : local;
            NSTimeInterval time = NSProcessInfo.processInfo.systemUptime;
            NSEvent *event = type == NSEventTypeMouseEntered || type == NSEventTypeMouseExited
                ? [NSEvent enterExitEventWithType:type location:location modifierFlags:0 timestamp:time
                    windowNumber:window.windowNumber context:nil eventNumber:1 trackingNumber:tracking userData:NULL]
                : [NSEvent mouseEventWithType:type location:location modifierFlags:0 timestamp:time windowNumber:window.windowNumber
                    context:nil eventNumber:1 clickCount:1 pressure:type == NSEventTypeLeftMouseUp ? 0 : 1];
            if (viaApp) [app sendEvent:event];
            else [window sendEvent:event];
        }
        Print(@{@"kind":@"owned-dispatch", @"through":viaApp ? @"NSApplication" : @"NSWindow", @"events":surface.events,
            @"key":@(window.keyWindow), @"system":PointValues(SystemPoint())});
    }
    NSCursor *localBefore = NSCursor.currentCursor;
    [NSCursor.IBeamCursor set];
    BOOL localBeam = [NSCursor.currentCursor.image.TIFFRepresentation isEqual:NSCursor.IBeamCursor.image.TIFFRepresentation];
    BOOL systemBeam = [NSCursor.currentSystemCursor.image.TIFFRepresentation isEqual:NSCursor.IBeamCursor.image.TIFFRepresentation];
    [localBefore set];
    [window orderOut:nil];
    CGError restore = CGWarpMouseCursorPosition(original);
    Pump(0.25);
    Print(@{@"kind":@"shape-recovery", @"localIBeam":@(localBeam), @"systemIBeam":@(systemBeam),
        @"warpRestore":@(restore), @"system":PointValues(SystemPoint()), @"expected":PointValues(original),
        @"cursorVisibleAfterRestore":@(visible ? (int)visible() : -1)});
    return shown || reassociated || restore ? 5 : 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "inventory")) {
            Inventory();
            return 0;
        }
        if (argc == 3 && !strcmp(argv[1], "local")) return Local((CGDirectDisplayID)atoi(argv[2]));
        return 2;
    }
}
