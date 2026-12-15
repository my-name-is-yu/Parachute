// Temporary screenshot harness for the PR. Not part of the app.
#import "Camera.h"
#import "Preview.h"
#import "Toast.h"
#import <objc/message.h>

static BOOL live = NO;

@implementation Camera {
    NSImageView *pipView;
}
- (instancetype)initWithDisplay:(NSView *)display menu:(NSMenu *)menu phone:(BOOL)phone { return [super init]; }
- (void)showPreviewIn:(NSView *)view {
    [pipView removeFromSuperview];
    pipView = nil;
    if (!view || !live) return;
    pipView = [NSImageView imageViewWithImage:[[NSImage alloc] initWithContentsOfFile:@".shots/scene.jpg"]];
    pipView.imageScaling = NSImageScaleAxesIndependently;
    pipView.frame = view.bounds;
    pipView.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    [view addSubview:pipView positioned:NSWindowBelow relativeTo:nil];
}
- (void)startOnlyDevice {}
- (void)stop { live = NO; [pipView removeFromSuperview]; pipView = nil; if (_changed) _changed(); }
- (BOOL)testRenderingIn:(NSView *)host { return YES; }
- (BOOL)streaming { return live; }
- (CameraState)state { return live ? CameraState::Live : CameraState::Off; }
- (NSString *)failureReason { return nil; }
@end

static void pump(double seconds) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }

static void capture(NSRect rect, NSString *name) {
    double top = NSMaxY(NSScreen.screens.firstObject.frame);
    NSString *region = [NSString stringWithFormat:@"%d,%d,%d,%d",(int)NSMinX(rect),(int)(top-NSMaxY(rect)),(int)NSWidth(rect),(int)NSHeight(rect)];
    NSTask *task = [NSTask launchedTaskWithLaunchPath:@"/usr/sbin/screencapture"
        arguments:@[@"-x",@"-R",region,[NSString stringWithFormat:@"out/%@.png",name]]];
    [task waitUntilExit];
    NSLog(@"captured %@ %@",name,region);
}

static void select(Preview *p, NSMenu *menu, NSInteger tag) {
    ((void (*)(id,SEL,id))objc_msgSend)(p,NSSelectorFromString(@"selectMode:"),[menu itemWithTag:tag]);
    pump(.4);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *tag = [NSString stringWithUTF8String:argv[1]];
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app finishLaunching];
        NSScreen *main = NSScreen.screens.firstObject;
        for (NSString *look in @[@"light",@"dark"]) {
            app.appearance = [NSAppearance appearanceNamed:[look isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
            NSWindow *back = [[NSWindow alloc] initWithContentRect:main.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
            back.backgroundColor = [look isEqual:@"dark"] ? [NSColor colorWithSRGBRed:.17 green:.18 blue:.21 alpha:1]
                                                          : [NSColor colorWithSRGBRed:.86 green:.88 blue:.92 alpha:1];
            [back orderFrontRegardless];
            CameraView *display = [[CameraView alloc] initWithFrame:NSMakeRect(0,0,1280,720)];
            display.sourceName = @"Mac";
            NSMenu *menu = [NSMenu new];
            Preview *p = [[Preview alloc] initWithDisplay:display screen:main menu:menu phone:NO];
            [p onChange:nil];
            Camera *camera = [p valueForKey:@"camera"];
            NSRect v = main.visibleFrame;
            [p setValue:[NSValue valueWithRect:NSMakeRect(NSMidX(v)-300,NSMidY(v)-60,320,180)] forKey:@"cardFrame"];
            live = YES;
            select(p,menu,2);
            if (camera.changed) camera.changed();
            [camera showPreviewIn:[p valueForKey:@"card"]];
            NSPanel *panel = [p valueForKey:@"panel"];
            NSView *surface = panel.contentView;
            pump(.3);
            NSString *pre = [NSString stringWithFormat:@"%@-%@",tag,look];
            capture(NSInsetRect(panel.frame,-28,-28),[pre stringByAppendingString:@"-card"]);
            [surface mouseEntered:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSMakePoint(50,50)
                modifierFlags:0 timestamp:0 windowNumber:panel.windowNumber context:nil eventNumber:0 trackingNumber:0 userData:nullptr]];
            pump(.3);
            capture(NSInsetRect(panel.frame,-28,-28),[pre stringByAppendingString:@"-hover"]);
            NSButton *hide = [p valueForKey:@"hide"];
            NSRect onScreen = [panel convertRectToScreen:[hide convertRect:hide.bounds toView:nil]];
            CGWarpMouseCursorPosition(CGPointMake(NSMidX(onScreen),NSMaxY(main.frame)-NSMidY(onScreen)));
            pump(.3);
            NSRect f = panel.frame;
            NSRect area = NSMakeRect(NSMinX(f)-40,NSMinY(f)-90,NSWidth(f)+40+380,NSHeight(f)+90+40);
            [hide performClick:nil];
            // The toast is excluded from screen capture in the app; allow it here only for the screenshot.
            Toast.current.panel.sharingType = NSWindowSharingReadOnly;
            pump(.5);
            capture(area,[pre stringByAppendingString:@"-closed"]);
            pump(3.4);
            [p close];
            [back orderOut:nil];
            pump(.3);
        }
    }
    return 0;
}
