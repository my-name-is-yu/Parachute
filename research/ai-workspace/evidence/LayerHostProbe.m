#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>

@interface CAContext : NSObject
+ (instancetype)contextWithCGSConnection:(uint32_t)connection options:(NSDictionary *)options;
@property (readonly) uint32_t contextId;
@property (strong) CALayer *layer;
@end

@interface CALayerHost : CALayer
@property uint32_t contextId;
@end

static id windowContext(uint32_t wid) {
    void *sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
    if (!sky) return nil;
    uint32_t (*connection)(void) = dlsym(sky, "CGSMainConnectionID");
    id (*getContext)(uint32_t, uint32_t) = dlsym(sky, "SLSGetWindowLayerContext");
    return connection && getContext ? getContext(connection(), wid) : nil;
}

static NSWindow *show(NSString *title, NSRect frame, CALayer *layer) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered defer:NO];
    window.title = title;
    window.contentView.wantsLayer = YES;
    window.contentView.layer.backgroundColor = NSColor.blackColor.CGColor;
    layer.frame = window.contentView.bounds;
    if (layer) [window.contentView.layer addSublayer:layer];
    [window orderFrontRegardless];
    return window;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSString *mode = @(argv[1]);
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app finishLaunching];
        uint32_t number = (uint32_t)strtoul(argv[2], NULL, 10);
        if ([mode isEqualToString:@"lookup"]) {
            NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, number));
            NSDictionary *row = rows.firstObject;
            if (![row[(id)kCGWindowNumber] isEqual:@(number)]) return 3;
            id context = windowContext(number);
            printf("wid=%u pid=%d context=%s\n", number, [row[(id)kCGWindowOwnerPID] intValue],
                   context ? object_getClassName(context) : "nil");
            return context ? 0 : 4;
        }
        NSRect box = NSMakeRect(165, 100, 320, 180);
        if ([mode isEqualToString:@"produce"]) {
            const int duration = (int)number;
            uint32_t (*connection)(void) = dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
            if (!connection || duration <= 0) return 3;
            CAContext *context = [CAContext contextWithCGSConnection:connection() options:@{}];
            CATextLayer *marker = [CATextLayer layer];
            marker.frame = (CGRect){CGPointZero, box.size};
            marker.fontSize = 38;
            marker.foregroundColor = NSColor.whiteColor.CGColor;
            marker.alignmentMode = kCAAlignmentCenter;
            context.layer = marker;
            if (!context.contextId) return 4;
            NSWindow *window __attribute__((objc_precise_lifetime)) = show(@"Owned layer producer", box, nil);
            id owned = windowContext((uint32_t)window.windowNumber);
            printf("context=%u ownWID=%ld windowContext=%s\n", context.contextId, (long)window.windowNumber,
                   owned ? object_getClassName(owned) : "nil");
            fflush(stdout);
            __block uint32_t tick = 0;
            [NSTimer scheduledTimerWithTimeInterval:0.35 repeats:YES block:^(NSTimer *timer) {
                marker.string = [NSString stringWithFormat:@"HOST TICK %u", ++tick];
                marker.backgroundColor = (tick % 2 ? NSColor.systemBlueColor : NSColor.systemGreenColor).CGColor;
                printf("heartbeat=%u context=%u\n", tick, context.contextId);
                fflush(stdout);
            }];
            [NSTimer scheduledTimerWithTimeInterval:duration repeats:NO block:^(NSTimer *timer) { [app stop:nil]; exit(0); }];
            [app run];
            return 0;
        }
        if (![mode isEqualToString:@"host"] || !number) return 2;
        CALayerHost *layer = [CALayerHost layer];
        layer.contextId = number;
        box.origin.x += 345;
        NSWindow *window __attribute__((objc_precise_lifetime)) = show(@"Layer host consumer", box, layer);
        printf("host=%u wid=%ld\n", number, (long)window.windowNumber);
        fflush(stdout);
        [app run];
    }
    return 0;
}
