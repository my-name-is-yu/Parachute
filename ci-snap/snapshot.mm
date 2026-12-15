#import <AppKit/AppKit.h>
#import "Preview.h"

@interface Preview (Snapshot)
- (void)show:(int)mode;
@end

static void pump(double seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) {
        NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:.02]
            inMode:NSDefaultRunLoopMode dequeue:YES];
        if (e) [NSApp sendEvent:e];
    }
}

static void capture(NSWindow *window, NSString *path) {
    NSTask *task = [NSTask launchedTaskWithLaunchPath:@"/usr/sbin/screencapture"
        arguments:@[@"-x", @"-o", [NSString stringWithFormat:@"-l%ld", (long)window.windowNumber], path]];
    [task waitUntilExit];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *dir = [NSString stringWithUTF8String:argv[1]];
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        NSScreen *screen = NSScreen.mainScreen;
        for (int phone = 0; phone < 2; ++phone) {
            CameraView *display = [[CameraView alloc] initWithFrame:NSMakeRect(0,0,1280,720)];
            display.sourceName = phone ? @"iPhone" : @"Mac";
            Preview *preview = [[Preview alloc] initWithDisplay:display screen:screen menu:[NSMenu new] phone:phone];
            [preview show:1];
            NSWindow *panel = [preview valueForKey:@"panel"];
            [panel.contentView mouseEntered:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSMakePoint(50,50)
                modifierFlags:0 timestamp:0 windowNumber:panel.windowNumber context:nil eventNumber:0 trackingNumber:0 userData:nullptr]];
            pump(1);
            NSString *name = phone ? @"phone" : @"mac";
            capture(panel, [dir stringByAppendingFormat:@"/%@-card.png", name]);
            [preview show:2];
            pump(1);
            capture(panel, [dir stringByAppendingFormat:@"/%@-icon.png", name]);
            [preview show:0];
        }
    }
    return 0;
}
