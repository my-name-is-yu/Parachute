#import "Dock.h"
#include <cassert>
#include <cstdio>
#include <initializer_list>

// This executable runs inside a temporary bundle with its own preferences.
// Observe our own drawing context without accessing other apps or the screen.
@interface TestTile : ParachuteDock
@end

@implementation TestTile {
    CGContextRef bitmap;
}
- (void)drawRect:(NSRect)rect {
    [super drawRect:rect];
    auto ctx=NSGraphicsContext.currentContext.CGContext;
    if (bitmap!=ctx) {
        if (bitmap) CGContextRelease(bitmap);
        bitmap=CGContextRetain(ctx);
    }
}
- (uint64_t)checksum {
    if (!bitmap || !CGBitmapContextGetWidth(bitmap)) return 0;
    auto p=static_cast<const unsigned char *>(CGBitmapContextGetData(bitmap));
    if (!p) return 0;
    uint64_t hash=1;
    auto n=CGBitmapContextGetBytesPerRow(bitmap)*CGBitmapContextGetHeight(bitmap);
    for (size_t i=0;i<n;i+=17) hash=hash*31+p[i];
    return hash;
}
- (void)dealloc {
    if (bitmap) CGContextRelease(bitmap);
}
@end

static void pump(double seconds) {
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:seconds];
    while (until.timeIntervalSinceNow>0) @autoreleasepool {
        NSEvent *event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:until
            inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
    }
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"ShowInDock"];
        // An early stop must cancel restoration before the next run-loop turn.
        auto cancelled=[TestTile new];
        [cancelled installInMenu:[NSMenu new]];
        [cancelled stop];
        pump(.06);
        assert(!NSApp.dockTile.contentView);
        NSMenu *menu=[NSMenu new];
        TestTile *tile=[TestTile new];
        [tile installInMenu:menu];
        auto toggle=[&]{ [menu performActionForItemAtIndex:0]; };
        assert(!menu.itemArray.firstObject.state);
        auto running=[&](bool expected) {
            NSTimer *timer=[tile valueForKey:@"timer"];
            id link=[tile valueForKey:@"link"];
            assert((timer.valid || link!=nil)==expected);
            assert(!timer.valid || !link);
        };
        auto post=[](NSNotificationName name) {
            [NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:name object:nil];
        };
        auto released=[&]{
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
            assert(![tile valueForKey:@"artwork"]);
#endif
            for (NSString *key in @[@"sky",@"canopy",@"numbers",@"clouds",@"countTint"])
                assert(![tile valueForKey:key]);
        };
        BOOL motion=!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        pump(.4);
        running(false);
        assert(menu.itemArray.firstObject.state && NSApp.dockTile.contentView==tile);
        released();
        [NSApp.dockTile display];
        released();

        [tile showCount:1];
        pump(.025);
        [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
        [tile showCount:2];
        pump(.03);
        [tile showCount:1];
        pump(.8);
        running(motion);
        if (motion) {
            assert([[tile valueForKey:@"timer"] timeInterval]==.125);
            if ([tile valueForKey:@"clouds"]) assert([tile valueForKey:@"countTint"]);
            uint64_t first=tile.checksum;
            pump(.4);
            if (first) assert(first!=tile.checksum);
        }
        post(NSWorkspaceScreensDidSleepNotification);
        running(false);
        released();
        [NSApp.dockTile display];
        released();
        [tile showCount:2];
        running(false);
        post(NSWorkspaceSessionDidResignActiveNotification);
        post(NSWorkspaceScreensDidWakeNotification);
        running(false);
        post(NSWorkspaceSessionDidBecomeActiveNotification);
        running(motion);

        for (int count=1;count<=12;count++) {
            [tile showCount:count];
            pump(.09);
        }
        assert([[tile valueForKey:@"current"] intValue]==10);
        id stamp=[tile valueForKey:@"changed"];
        [tile showCount:42];
        assert([stamp isEqual:[tile valueForKey:@"changed"]]);

        [tile setValue:@YES forKey:@"reduced"];
        [tile showCount:1];
        running(false);
        [tile showCount:0];
        assert(NSApp.dockTile.contentView==tile);
        running(false);
        [tile setValue:@NO forKey:@"reduced"];
        [tile showCount:1];
        pump(.14);
        [tile showCount:0];
        pump(.05);
        [tile showCount:2];
        pump(.4);
        running(true);

        toggle();
        running(false);
        assert(!NSApp.dockTile.contentView);
        toggle();
        running(motion);
        [tile showCount:0];
        pump(1.1);
        running(false);
        assert(NSApp.dockTile.contentView==tile);
        released();
        auto still=tile.checksum;
        pump(.3);
        assert(still==tile.checksum);
        [tile stop];
        running(false);
        released();
        assert(!NSApp.dockTile.contentView);
        puts("Dock lifecycle, motion and count checks passed");
    }
}
