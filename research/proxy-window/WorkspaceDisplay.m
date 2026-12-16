#import "WorkspaceDisplay.h"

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
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@property(readonly) CGDirectDisplayID displayID;
@end

id CreateWorkspaceDisplay(void) {
    return CreateSizedWorkspaceDisplay(1280, 720);
}

id CreateSizedWorkspaceDisplay(unsigned width, unsigned height) {
    if (!NSClassFromString(@"CGVirtualDisplay")) return nil;
    CGVirtualDisplayDescriptor *descriptor = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    descriptor.name = @"Parachute Workspace";
    descriptor.queue = dispatch_get_main_queue();
    descriptor.vendorID = 0x5052;
    descriptor.productID = 0x50;
    descriptor.serialNum = getpid();
    descriptor.maxPixelsWide = width;
    descriptor.maxPixelsHigh = height;
    descriptor.sizeInMillimeters = CGSizeMake(320, 180);
    descriptor.redPrimary = CGPointMake(.64, .33);
    descriptor.greenPrimary = CGPointMake(.30, .60);
    descriptor.bluePrimary = CGPointMake(.15, .06);
    descriptor.whitePoint = CGPointMake(.3127, .3290);
    CGVirtualDisplayMode *mode = [[NSClassFromString(@"CGVirtualDisplayMode") alloc]
                                  initWithWidth:width height:height refreshRate:60];
    CGVirtualDisplaySettings *settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
    if (!descriptor || !mode || !settings) return nil;
    settings.modes = @[mode];
    CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:descriptor];
    return [display applySettings:settings] ? display : nil;
}

CGDirectDisplayID WorkspaceDisplayID(id display) {
    return [(CGVirtualDisplay *)display displayID];
}

NSScreen *WorkspaceScreen(CGDirectDisplayID display) {
    if (!display || !CGDisplayIsActive(display) || CGDisplayIsMain(display) || CGDisplayIsInMirrorSet(display)) return nil;
    for (NSScreen *screen in NSScreen.screens)
        if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == display) return screen;
    return nil;
}
