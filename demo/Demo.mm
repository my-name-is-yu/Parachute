// Scripted demo for PR media only. Drives the real Preview class with local events and records the screen.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <ImageIO/ImageIO.h>
#import <objc/message.h>
#import "Preview.h"
#import <AVFoundation/AVFoundation.h>

static NSWindow *cursorWindow;
static NSImageView *cursorView;
static NSPoint cursorAt;
static dispatch_source_t recorder;
static NSString *outDir;
static int frameNo;

static void wait(double s) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:s];
    while (end.timeIntervalSinceNow > 0) {
        NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:.004]
            inMode:NSDefaultRunLoopMode dequeue:YES];
        if (e) [NSApp sendEvent:e];
    }
}
static void setCursor(NSCursor *c) { cursorView.image = c.image; cursorView.toolTip = nil; }
static void placeCursor(NSPoint p) {
    cursorAt = p;
    NSPoint hot = NSCursor.arrowCursor.hotSpot;
    NSSize sz = cursorView.image.size;
    [cursorWindow setFrame:NSMakeRect(p.x-hot.x, p.y-(sz.height-hot.y), sz.width, sz.height) display:YES];
}
static double ease(double t) { return t<.5 ? 4*t*t*t : 1-pow(-2*t+2,3)/2; }
static void moveCursor(NSPoint to, double d) {
    NSPoint from = cursorAt;
    CFTimeInterval s = CACurrentMediaTime();
    for (;;) {
        double t = MIN(1,(CACurrentMediaTime()-s)/d), p = ease(t);
        placeCursor(NSMakePoint(from.x+(to.x-from.x)*p, from.y+(to.y-from.y)*p));
        if (t >= 1) break;
        wait(1./60);
    }
}
static NSPanel *panelOf(Preview *p) { return [p valueForKey:@"panel"]; }
static NSEvent *mouse(NSPanel *w, NSEventType type, NSPoint screen, NSInteger clicks) {
    NSPoint local = NSMakePoint(screen.x-w.frame.origin.x, screen.y-w.frame.origin.y);
    return [NSEvent mouseEventWithType:type location:local modifierFlags:0 timestamp:CACurrentMediaTime()
        windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:clicks pressure:1];
}
static void drag(Preview *p, NSPoint from, NSPoint to, double d) {
    moveCursor(from, .5);
    NSPanel *w = panelOf(p);
    setCursor(NSCursor.closedHandCursor);
    [w.contentView mouseDown:mouse(w,NSEventTypeLeftMouseDown,from,1)];
    wait(.15);
    CFTimeInterval s = CACurrentMediaTime();
    for (;;) {
        double t = MIN(1,(CACurrentMediaTime()-s)/d), q = ease(t);
        NSPoint at = NSMakePoint(from.x+(to.x-from.x)*q, from.y+(to.y-from.y)*q);
        placeCursor(at);
        [w.contentView mouseDragged:mouse(w,NSEventTypeLeftMouseDragged,at,1)];
        if (t >= 1) break;
        wait(1./60);
    }
    wait(.1);
    [w.contentView mouseUp:mouse(w,NSEventTypeLeftMouseUp,to,1)];
    setCursor(NSCursor.arrowCursor);
}
static void click(Preview *p, NSPoint at, NSInteger clicks) {
    moveCursor(at, .5);
    NSPanel *w = panelOf(p);
    for (NSInteger i=1; i<=clicks; i++) {
        [w.contentView mouseDown:mouse(w,NSEventTypeLeftMouseDown,at,i)];
        wait(.05);
        [w.contentView mouseUp:mouse(w,NSEventTypeLeftMouseUp,at,i)];
        wait(.08);
    }
}
// A quick, straight drag released while still moving.
static void flick(Preview *p, NSPoint from, NSPoint to, double d) {
    moveCursor(from, .5);
    NSPanel *w = panelOf(p);
    setCursor(NSCursor.closedHandCursor);
    [w.contentView mouseDown:mouse(w,NSEventTypeLeftMouseDown,from,1)];
    wait(.12);
    CFTimeInterval s = CACurrentMediaTime();
    for (;;) {
        double t = MIN(1,(CACurrentMediaTime()-s)/d);
        NSPoint at = NSMakePoint(from.x+(to.x-from.x)*t, from.y+(to.y-from.y)*t);
        placeCursor(at);
        [w.contentView mouseDragged:mouse(w,NSEventTypeLeftMouseDragged,at,1)];
        if (t >= 1) break;
        wait(1./120);
    }
    [w.contentView mouseUp:mouse(w,NSEventTypeLeftMouseUp,to,1)];
    setCursor(NSCursor.arrowCursor);
}
static NSWindow *captionWindow;
static NSTextField *captionText;
static void caption(NSString *text) {
    if (!captionWindow) {
        NSRect vis = NSScreen.screens.firstObject.visibleFrame;
        captionWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMidX(vis)-170,NSMinY(vis)+40,340,40)
            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        captionWindow.opaque = NO;
        captionWindow.backgroundColor = NSColor.clearColor;
        captionWindow.level = NSStatusWindowLevel;
        captionWindow.ignoresMouseEvents = YES;
        NSView *pill = [NSView new];
        pill.wantsLayer = YES;
        pill.layer.cornerRadius = 20;
        pill.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:.55].CGColor;
        captionWindow.contentView = pill;
        captionText = [NSTextField labelWithString:@""];
        captionText.font = [NSFont systemFontOfSize:17 weight:NSFontWeightMedium];
        captionText.textColor = NSColor.whiteColor;
        captionText.alignment = NSTextAlignmentCenter;
        captionText.frame = NSMakeRect(0,9,340,22);
        [pill addSubview:captionText];
    }
    captionText.stringValue = text ?: @"";
    if (text) [captionWindow orderFrontRegardless]; else [captionWindow orderOut:nil];
}
// Two-finger scrolling as the trackpad sends it: a began phase, changes at 60 Hz, then ended.
static void swipe(Preview *p, NSPoint by, double d) {
    NSView *view = panelOf(p).contentView;
    auto send = [&](int phase, double dx, double dy) {
        CGEventRef ref = CGEventCreateScrollWheelEvent(nullptr,kCGScrollEventUnitPixel,2,0,0);
        CGEventSetTimestamp(ref,(CGEventTimestamp)(NSProcessInfo.processInfo.systemUptime*1e9));
        CGEventSetIntegerValueField(ref,kCGScrollWheelEventIsContinuous,1);
        CGEventSetIntegerValueField(ref,kCGScrollWheelEventScrollPhase,phase);
        CGEventSetDoubleValueField(ref,kCGScrollWheelEventPointDeltaAxis1,dy);
        CGEventSetDoubleValueField(ref,kCGScrollWheelEventPointDeltaAxis2,dx);
        CGEventSetDoubleValueField(ref,kCGScrollWheelEventFixedPtDeltaAxis1,dy);
        CGEventSetDoubleValueField(ref,kCGScrollWheelEventFixedPtDeltaAxis2,dx);
        NSEvent *e = [NSEvent eventWithCGEvent:ref];
        CFRelease(ref);
        [view scrollWheel:e];
        return e;
    };
    NSEvent *first = send(kCGScrollPhaseBegan,0,0);
    double sign = first.directionInvertedFromDevice ? 1 : -1;
    int steps = (int)(d*60);
    for (int i=0; i<steps; i++) {
        double k = 1./steps;
        send(kCGScrollPhaseChanged, sign*by.x*k, -sign*by.y*k);
        NSPoint at = cursorAt;
        placeCursor(NSMakePoint(at.x+by.x*k, at.y+by.y*k));
        wait(1./60);
    }
    send(kCGScrollPhaseEnded,0,0);
}
static void pinch(Preview *p, double total, double d) {
    SEL sel = NSSelectorFromString(@"pinch:phase:");
    if (![p respondsToSelector:sel]) { wait(d); return; }
    auto call = [&](double m, NSEventPhase phase) { ((void(*)(id,SEL,double,NSEventPhase))objc_msgSend)(p, sel, m, phase); };
    call(0,NSEventPhaseBegan);
    int steps = (int)(d*60);
    double k = pow(1+total, 1./steps)-1;
    for (int i=0; i<steps; i++) { call(k,NSEventPhaseChanged); wait(1./60); }
    call(0,NSEventPhaseEnded);
}
static void hover(Preview *p, BOOL inside) {
    NSPanel *w = panelOf(p);
    NSEvent *e = [NSEvent enterExitEventWithType:inside ? NSEventTypeMouseEntered : NSEventTypeMouseExited
        location:NSMakePoint(50,50) modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil
        eventNumber:0 trackingNumber:0 userData:nullptr];
    if (inside) [w.contentView mouseEntered:e]; else [w.contentView mouseExited:e];
}
static NSPoint center(Preview *p) { NSRect f = panelOf(p).frame; return NSMakePoint(NSMidX(f),NSMidY(f)); }
static NSPoint controlPoint(Preview *p, NSString *key) {
    NSButton *b = [p valueForKey:key];
    NSRect r = [b convertRect:b.bounds toView:nil];
    NSRect f = panelOf(p).frame;
    return NSMakePoint(f.origin.x+NSMidX(r), f.origin.y+NSMidY(r));
}
static void pressControl(Preview *p, NSString *key) {
    moveCursor(controlPoint(p,key), .45);
    wait(.2);
    [(NSButton *)[p valueForKey:key] performClick:nil];
}

static NSImage *fakeVideo(BOOL phone) {
    return [NSImage imageWithSize:NSMakeSize(640,360) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSGradient *sky = [[NSGradient alloc] initWithColors:phone
            ? @[[NSColor colorWithRed:.55 green:.70 blue:.62 alpha:1],[NSColor colorWithRed:.93 green:.96 blue:.92 alpha:1]]
            : @[[NSColor colorWithRed:.78 green:.66 blue:.55 alpha:1],[NSColor colorWithRed:.97 green:.95 blue:.92 alpha:1]]];
        [sky drawInRect:r angle:90];
        [[NSColor colorWithWhite:1 alpha:.9] setFill];
        [[NSBezierPath bezierPathWithRect:NSMakeRect(420,150,180,200)] fill];
        [[NSColor colorWithRed:.25 green:.22 blue:.22 alpha:1] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(250,140,140,160)] fill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(180,-60,280,210) xRadius:100 yRadius:100] fill];
        return YES;
    }];
}
static void addVideo(Preview *p) {
    NSView *card = [p valueForKey:@"card"];
    NSImageView *v = [NSImageView imageViewWithImage:fakeVideo([[p valueForKey:@"phone"] boolValue])];
    v.imageScaling = NSImageScaleAxesIndependently;
    v.frame = card.bounds;
    v.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    [card addSubview:v];
}
static void show(Preview *p, long mode) { ((void(*)(id,SEL,long))objc_msgSend)(p, NSSelectorFromString(@"show:"), mode); }

static void startRecording(NSString *dir) {
    outDir = dir;
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    dispatch_queue_t q = dispatch_queue_create("rec", DISPATCH_QUEUE_SERIAL);
    recorder = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,q);
    dispatch_source_set_timer(recorder, DISPATCH_TIME_NOW, NSEC_PER_SEC/30, NSEC_PER_MSEC);
    CGRect bounds = CGDisplayBounds(CGMainDisplayID());
    dispatch_source_set_event_handler(recorder, ^{
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        CGImageRef img = CGWindowListCreateImage(bounds, kCGWindowListOptionOnScreenOnly, kCGNullWindowID, kCGWindowImageNominalResolution);
#pragma clang diagnostic pop
        if (!img) return;
        NSString *path = [outDir stringByAppendingFormat:@"/%05d.jpg", frameNo++];
        CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], CFSTR("public.jpeg"), 1, NULL);
        CGImageDestinationAddImage(d, img, (__bridge CFDictionaryRef)@{(id)kCGImageDestinationLossyCompressionQuality:@.85});
        CGImageDestinationFinalize(d);
        CFRelease(d);
        CGImageRelease(img);
    });
    dispatch_resume(recorder);
}
static void stopRecording() { dispatch_source_cancel(recorder); wait(.2); }

// A full-resolution still of a screen region around the given previews.
static void still(NSString *path, NSRect region) {
    CGRect main = CGDisplayBounds(CGMainDisplayID());
    CGRect r = CGRectMake(region.origin.x, main.size.height-NSMaxY(region), region.size.width, region.size.height);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CGImageRef img = CGWindowListCreateImage(r, kCGWindowListOptionOnScreenOnly, kCGNullWindowID, kCGWindowImageBestResolution);
#pragma clang diagnostic pop
    if (!img) return;
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(d, img, nil);
    CGImageDestinationFinalize(d);
    CFRelease(d);
    CGImageRelease(img);
}
static void live(Preview *p) {
    // Mark the camera as running without opening a device, so the icon shows its live state.
    [[p valueForKey:@"camera"] setValue:[AVCaptureSession new] forKey:@"session"];
    SEL ring = NSSelectorFromString(@"updateRing");
    if ([p respondsToSelector:ring]) ((void(*)(id,SEL))objc_msgSend)(p, ring);
}
static void call(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if ([target respondsToSelector:sel]) ((void(*)(id,SEL,id))objc_msgSend)(target, sel, nil);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *scene = argc > 1 ? @(argv[1]) : @"throw";
        NSString *dir = argc > 2 ? @(argv[2]) : @"/tmp/frames";
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app finishLaunching];
        if (![scene isEqual:@"relaunch"]) {
            for (NSString *k in @[@"PreviewFrame.Mac",@"PreviewFrame.iPhone",@"PreviewMode.Mac",@"PreviewMode.iPhone"])
                [NSUserDefaults.standardUserDefaults removeObjectForKey:k];
        }
        NSScreen *main = NSScreen.screens.firstObject;
        NSWindow *back = [[NSWindow alloc] initWithContentRect:main.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        back.level = NSNormalWindowLevel;
        back.contentView = [NSView new];
        back.contentView.wantsLayer = YES;
        CAGradientLayer *g = [CAGradientLayer layer];
        g.colors = @[(id)[NSColor colorWithRed:.20 green:.27 blue:.40 alpha:1].CGColor,(id)[NSColor colorWithRed:.45 green:.50 blue:.62 alpha:1].CGColor];
        back.contentView.layer = g;
        [back orderFrontRegardless];
        cursorWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,32,32) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        cursorWindow.opaque = NO;
        cursorWindow.backgroundColor = NSColor.clearColor;
        cursorWindow.ignoresMouseEvents = YES;
        cursorWindow.level = NSScreenSaverWindowLevel;
        cursorView = [NSImageView imageViewWithImage:NSCursor.arrowCursor.image];
        cursorWindow.contentView = cursorView;
        setCursor(NSCursor.arrowCursor);
        NSRect vis = main.visibleFrame;
        placeCursor(NSMakePoint(NSMidX(vis), NSMidY(vis)));
        [cursorWindow orderFrontRegardless];

        CameraView *dm = [CameraView new]; dm.sourceName = @"Mac";
        CameraView *dp = [CameraView new]; dp.sourceName = @"iPhone";
        NSMenu *root = [NSMenu new], *mm = [NSMenu new], *pm = [NSMenu new];
        Preview *mac = [[Preview alloc] initWithDisplay:dm screen:main menu:mm phone:NO];
        Preview *phone = [[Preview alloc] initWithDisplay:dp screen:main menu:pm phone:YES];
        [mac addPairControls:root other:phone];
        if ([scene isEqual:@"setup"]) {
            // First run for the relaunch scene: leave the iPhone preview collapsed and the Mac preview open.
            show(mac, 1);
            show(phone, 1);
            wait(.5);
            show(phone, 2);
            wait(.5);
            return 0;
        }
        if ([scene isEqual:@"stills"]) {
            // Corner close-ups: two icons with the Mac camera live, then one icon hovered.
            show(mac, 1); show(phone, 1);
            live(mac);
            wait(.6);
            show(mac, 2); show(phone, 2);
            live(mac);
            wait(.8);
            NSRect corner = NSMakeRect(NSMaxX(vis)-200, NSMinY(vis), 200, 90);
            still([dir stringByAppendingPathComponent:@"icons.png"], corner);
            hover(phone, YES);
            wait(.6);
            still([dir stringByAppendingPathComponent:@"icon-hover.png"], corner);
            hover(phone, NO);
            show(mac, 1);
            addVideo(mac);
            wait(.6);
            hover(mac, YES);
            wait(.6);
            NSRect f = panelOf(mac).frame;
            still([dir stringByAppendingPathComponent:@"card-hover.png"], NSInsetRect(f,-10,-10));
            return 0;
        }
        wait(.8);
        startRecording(dir);
        wait(.4);

        if ([scene isEqual:@"throw"]) {
            show(mac, 1); addVideo(mac);
            wait(1.0);
            NSPoint c = center(mac);
            caption(@"Flick up and to the left");
            flick(mac, c, NSMakePoint(c.x-110, c.y+90), .05);
            wait(1.3);
            c = center(mac);
            caption(@"Flick right");
            flick(mac, c, NSMakePoint(c.x+120, c.y), .05);
            wait(1.3);
            c = center(mac);
            caption(@"Flick down");
            flick(mac, c, NSMakePoint(c.x, c.y-110), .05);
            wait(1.3);
            caption(nil);
        } else if ([scene isEqual:@"tuck"]) {
            show(mac, 1); addVideo(mac);
            wait(1.0);
            NSPoint c = center(mac);
            caption(@"Push past the right edge");
            drag(mac, c, NSMakePoint(c.x+260, c.y+20), .8);
            wait(1.2);
            caption(@"Hover the icon");
            moveCursor(center(mac), .5);
            hover(mac, YES);
            wait(1.4);
            caption(@"Pull it toward the middle");
            hover(mac, NO);
            drag(mac, center(mac), NSMakePoint(NSMidX(vis)+60, NSMidY(vis)-80), .7);
            wait(1.4);
            caption(nil);
        } else if ([scene isEqual:@"fingers"]) {
            show(mac, 1); addVideo(mac);
            wait(1.0);
            moveCursor(center(mac), .5);
            caption(@"Two-finger swipe left");
            wait(.4);
            swipe(mac, NSMakePoint(-260, 30), .15);
            wait(1.3);
            moveCursor(center(mac), .5);
            caption(@"Pinch out");
            pinch(mac, .9, .6);
            wait(1.3);
            caption(@"Pinch in");
            pinch(mac, -.5, .6);
            wait(1.3);
            caption(nil);
        } else if ([scene isEqual:@"gather"]) {
            // Collapse previews that sit in different corners.
            show(mac, 1); addVideo(mac);
            show(phone, 1); addVideo(phone);
            live(mac);
            wait(.6);
            NSPoint c = center(phone);
            drag(phone, c, NSMakePoint(NSMinX(vis)+NSWidth(vis)*.25, NSMaxY(vis)-NSHeight(vis)*.2), .7);
            wait(1.0);
            caption(@"Collapse one, then the other");
            moveCursor(center(mac), .5);
            hover(mac, YES);
            wait(.4);
            pressControl(mac, @"fold");
            hover(mac, NO);
            live(mac);
            wait(1.0);
            moveCursor(center(phone), .6);
            hover(phone, YES);
            wait(.4);
            pressControl(phone, @"fold");
            hover(phone, NO);
            wait(1.4);
            caption(@"Drag the pile");
            drag(phone, center(phone), NSMakePoint(NSMaxX(vis)-60, NSMaxY(vis)-60), .7);
            wait(1.2);
            caption(@"Open the front one");
            click(phone, center(phone), 1);
            wait(1.4);
            caption(nil);
        } else if ([scene isEqual:@"both"]) {
            show(mac, 1); addVideo(mac);
            show(phone, 1); addVideo(phone);
            live(mac);
            wait(1.0);
            caption(@"Collapse Both Previews");
            show(mac, 2);
            show(phone, 2);
            live(mac);
            wait(1.2);
            caption(@"Hover an icon");
            moveCursor(center(phone), .5);
            hover(phone, YES);
            wait(1.4);
            hover(phone, NO);
            caption(@"Show Both Previews");
            call(mac, @"showBoth:");
            wait(1.4);
            caption(nil);
        } else if ([scene isEqual:@"relaunch"]) {
            caption(@"After relaunch");
            call(mac, @"restore");
            call(phone, @"restore");
            wait(1.5);
            caption(nil);
        }
        stopRecording();
        printf("frames: %d\n", frameNo);
        [mac close];
        [phone close];
    }
    return 0;
}
