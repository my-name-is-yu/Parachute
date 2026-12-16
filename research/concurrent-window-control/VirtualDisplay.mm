#import <AppKit/AppKit.h>

@interface CGVirtualDisplayDescriptor : NSObject
@property NSString *name;
@property dispatch_queue_t queue;
@property unsigned vendorID, productID, serialNum, maxPixelsWide, maxPixelsHigh;
@property CGSize sizeInMillimeters;
@property CGPoint redPrimary, greenPrimary, bluePrimary, whitePoint;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned)width height:(unsigned)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property NSArray *modes;
@property unsigned hiDPI;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@property(readonly) CGDirectDisplayID displayID;
@end

int main(int argc, const char *argv[]) {
    bool hidpi = argc == 3 && !strcmp(argv[2], "--hidpi");
    bool persistent = argc >= 2 && !strcmp(argv[1], "--persistent");
    int duration = argc >= 2 && !persistent ? atoi(argv[1]) : 32;
    if ((argc > 2 && !hidpi) || duration < 1 || duration > 240) return 2;
    @autoreleasepool {
        CGVirtualDisplayDescriptor *descriptor = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        if (!descriptor) return 3;
        descriptor.name = @"Parachute Experiment";
        descriptor.queue = dispatch_get_main_queue();
        descriptor.vendorID = 0x5052;
        descriptor.productID = 0x50;
        descriptor.serialNum = getpid();
        descriptor.maxPixelsWide = hidpi ? 2560 : 1280;
        descriptor.maxPixelsHigh = hidpi ? 1440 : 720;
        descriptor.sizeInMillimeters = CGSizeMake(320, 180);
        descriptor.redPrimary = CGPointMake(.64, .33);
        descriptor.greenPrimary = CGPointMake(.30, .60);
        descriptor.bluePrimary = CGPointMake(.15, .06);
        descriptor.whitePoint = CGPointMake(.3127, .3290);
        CGVirtualDisplayMode *mode = [[NSClassFromString(@"CGVirtualDisplayMode") alloc]
                                      initWithWidth:1280 height:720 refreshRate:60];
        CGVirtualDisplaySettings *settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        if (!mode || !settings) return 3;
        settings.modes = @[mode];
        if (hidpi) {
            if (![settings respondsToSelector:@selector(setHiDPI:)]) return 3;
            settings.hiDPI = 1;
        }
        CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:descriptor];
        if (![display applySettings:settings]) return 4;
        CGDirectDisplayID wid = display.displayID;
        for (unsigned tries = 0; tries < 20 && !CGDisplayIsActive(wid); ++tries)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
        if (!CGDisplayIsActive(wid) || CGDisplayIsMain(wid) || CGDisplayIsInMirrorSet(wid)) return 5;
        CGRect bounds = CGDisplayBounds(wid);
        printf("{\"kind\":\"virtual\",\"did\":%u,\"x\":%.0f,\"y\":%.0f,\"width\":%.0f,\"height\":%.0f}\n",
               wid, bounds.origin.x, bounds.origin.y, bounds.size.width, bounds.size.height);
        fflush(stdout);
        [NSRunLoop.currentRunLoop runUntilDate:persistent ? NSDate.distantFuture :
            [NSDate dateWithTimeIntervalSinceNow:duration]];
        (void)display.displayID;
    }
}
