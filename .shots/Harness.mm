// Temporary screenshot harness for the PR. Not part of the app.
#import "Camera.h"
#import "Preview.h"
#import <objc/message.h>
#include <initializer_list>

static NSInteger fakeState = 0; // 0 off, 1 starting, 2 live, 3 disconnected

@implementation Camera {
    NSImageView *pipView;
}
- (instancetype)initWithDisplay:(NSView *)display menu:(NSMenu *)menu phone:(BOOL)phone { return [super init]; }
- (void)showPreviewIn:(NSView *)view {
    [pipView removeFromSuperview];
    pipView = nil;
    if (!view || (fakeState != 2 && fakeState != 1)) return;
    pipView = [NSImageView imageViewWithImage:[[NSImage alloc] initWithContentsOfFile:@".shots/scene.jpg"]];
    pipView.imageScaling = NSImageScaleAxesIndependently;
    pipView.frame = view.bounds;
    pipView.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    [view addSubview:pipView];
}
- (void)startOnlyDevice {}
- (void)stop { fakeState = 0; [pipView removeFromSuperview]; pipView = nil; if (_changed) _changed(); }
- (BOOL)testRenderingIn:(NSView *)host { return YES; }
- (BOOL)streaming { return fakeState == 2; }
#ifdef AFTER
- (CameraState)state { return (CameraState)fakeState; }
#endif
@end

static void pump(double seconds) {
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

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

static NSView *find(NSView *root, NSString *cls) {
    for (NSView *v in root.subviews) if ([NSStringFromClass(v.class) isEqual:cls]) return v;
    return nil;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *tag = [NSString stringWithUTF8String:argv[1]];
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app finishLaunching];
        NSScreen *main = NSScreen.screens.firstObject;
        NSLog(@"screen %@ visible %@ scale %f",NSStringFromRect(main.frame),NSStringFromRect(main.visibleFrame),main.backingScaleFactor);
        // A plain backdrop so every shot has the same background.
        NSWindow *back = [[NSWindow alloc] initWithContentRect:main.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        back.backgroundColor = [NSColor colorWithSRGBRed:.86 green:.88 blue:.92 alpha:1];
        back.level = NSNormalWindowLevel;
        [back orderFrontRegardless];
        CameraView *display = [[CameraView alloc] initWithFrame:NSMakeRect(0,0,1280,720)];
        display.sourceName = @"Mac";
        NSMenu *menu = [NSMenu new];
        Preview *p = [[Preview alloc] initWithDisplay:display screen:main menu:menu phone:NO];
        Camera *camera = [p valueForKey:@"camera"];
        NSRect v = main.visibleFrame;
        [p setValue:[NSValue valueWithRect:NSMakeRect(NSMidX(v)-300,NSMidY(v)-60,320,180)] forKey:@"cardFrame"];
        NSPanel *panel = nil;
        NSArray *states = @[@"off",@"starting",@"live",@"disconnected"];
        for (NSInteger s : {2,1,3}) {
            fakeState = s;
            if (camera.changed) camera.changed();
            select(p,menu,2);
            if (s == 2 || s == 1) [camera showPreviewIn:[p valueForKey:@"card"]];
            panel = [p valueForKey:@"panel"];
            pump(.3);
            capture(NSInsetRect(panel.frame,-28,-28),[NSString stringWithFormat:@"%@-card-%@",tag,states[s]]);
            if (s == 2) {
                NSView *badge = find(panel.contentView,@"Badge");
                if (badge) {
                    [badge mouseEntered:[NSEvent new]];
                    pump(.2);
                    capture(NSInsetRect(panel.frame,-28,-28),[NSString stringWithFormat:@"%@-card-live-hover",tag]);
                    [badge mouseExited:[NSEvent new]];
                }
                select(p,menu,3);
                pump(.3);
                capture(NSInsetRect(panel.frame,-28,-28),[NSString stringWithFormat:@"%@-icon-live",tag]);
                if (badge) {
                    [badge mouseEntered:[NSEvent new]];
                    pump(.2);
                    capture(NSInsetRect(panel.frame,-28,-28),[NSString stringWithFormat:@"%@-icon-live-hover",tag]);
                    [badge mouseExited:[NSEvent new]];
                }
                select(p,menu,2);
                [camera showPreviewIn:[p valueForKey:@"card"]];
                // Close with the x button, as a person would, with the pointer on it.
                NSButton *hide = [p valueForKey:@"hide"];
                hide.hidden = NO;
                ((NSButton *)[p valueForKey:@"fold"]).hidden = NO;
                NSRect inWindow = [hide convertRect:hide.bounds toView:nil];
                NSRect onScreen = [panel convertRectToScreen:inWindow];
                double top = NSMaxY(main.frame);
                CGWarpMouseCursorPosition(CGPointMake(NSMidX(onScreen),top-NSMidY(onScreen)));
                pump(.3);
                NSRect f = panel.frame;
                NSRect area = NSMakeRect(NSMinX(f)-40,NSMinY(f)-90,NSWidth(f)+40+380,NSHeight(f)+90+40);
                capture(area,[NSString stringWithFormat:@"%@-close-before",tag]);
                [hide performClick:nil];
                pump(.5);
                capture(area,[NSString stringWithFormat:@"%@-close-after",tag]);
                pump(3.2);
                capture(area,[NSString stringWithFormat:@"%@-close-after-3s",tag]);
            }
        }
        [back orderOut:nil];
    }
    return 0;
}
