#import <Carbon/Carbon.h>
#include "Cursor.hpp"
#import "Intro.h"
#import "Preview.h"
#import "Toast.h"
#import "CameraState.h"
#import "Glyphs.h"
#import <AppKit/AppKit.h>
#include <cstring>

// Private CoreGraphics interfaces. Resolve classes at runtime.
@interface CGVirtualDisplayDescriptor : NSObject
@property NSString *name;
@property dispatch_queue_t queue;
@property unsigned vendorID, productID, serialNum, maxPixelsWide, maxPixelsHigh;
@property CGSize sizeInMillimeters;
@property CGPoint redPrimary, greenPrimary, bluePrimary, whitePoint;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned)w height:(unsigned)h refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property NSArray *modes;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)desc;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@property(readonly) CGDirectDisplayID displayID;
@end

static NSObject *createDisplay(NSString *name, unsigned serial, CGDirectDisplayID *outID) {
    CGVirtualDisplayDescriptor *d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    d.name = name;
    d.queue = dispatch_get_main_queue();
    d.vendorID = 0x5052;
    d.productID = serial;
    d.serialNum = d.productID;
    d.maxPixelsWide = 1280;
    d.maxPixelsHigh = 720;
    d.sizeInMillimeters = CGSizeMake(320, 180);
    d.redPrimary = CGPointMake(.64, .33);
    d.greenPrimary = CGPointMake(.30, .60);
    d.bluePrimary = CGPointMake(.15, .06);
    d.whitePoint = CGPointMake(.3127, .3290);
    CGVirtualDisplayMode *mode = [[NSClassFromString(@"CGVirtualDisplayMode") alloc]
        initWithWidth:1280 height:720 refreshRate:60];
    CGVirtualDisplaySettings *settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
    if (!d || !mode || !settings) return nil;
    settings.modes = @[mode];
    CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    if (![display applySettings:settings]) return nil;
    *outID = display.displayID;
    return display;
}

static NSScreen *target(CGDirectDisplayID ident) {
    if (CGDisplayIsMain(ident) || CGDisplayIsInMirrorSet(ident)) return nil;
    for (NSScreen *s in NSScreen.screens)
        if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == ident) return s;
    return nil;
}

// A timer or signal can fire while AppKit is waiting for its next event.
static void stopRunLoop() {
    [NSApp stop:nil];
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined
        location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0
        context:nil subtype:0 data1:0 data2:0] atStart:YES];
}

static void pump() {
    NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
        untilDate:[NSDate dateWithTimeIntervalSinceNow:.05] inMode:NSDefaultRunLoopMode dequeue:YES];
    if (event) [NSApp sendEvent:event];
}

// WindowServer may snap disconnected displays back to the desktop boundary.
struct Displays { CGDirectDisplayID mac, phone; };
static bool park(Displays ids) {
    double x = 0, y = 0, top = 0;
    for (NSScreen *s in NSScreen.screens) {
        auto sid = [s.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        if (sid == ids.mac || sid == ids.phone) continue;
        CGRect b = CGDisplayBounds(sid);
        x = MAX(x, CGRectGetMaxX(b));
        y = MAX(y, CGRectGetMaxY(b));
        top = MIN(top, CGRectGetMinY(b));
    }
    CGDisplayConfigRef cfg;
    if (CGBeginDisplayConfiguration(&cfg) != kCGErrorSuccess) return false;
    if (CGConfigureDisplayOrigin(cfg,ids.mac,x+64,y+64) != kCGErrorSuccess ||
        CGConfigureDisplayOrigin(cfg,ids.phone,x+64,top-720-64) != kCGErrorSuccess) {
        CGCancelDisplayConfiguration(cfg);
        return false;
    }
    return CGCompleteDisplayConfiguration(cfg,kCGConfigureForSession) == kCGErrorSuccess;
}

static bool isolated(NSScreen *screen) {
    if (!screen) return false;
    CGRect bounds = CGDisplayBounds([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue]);
    bounds.origin.y = CGRectGetHeight(CGDisplayBounds(CGMainDisplayID())) - CGRectGetMaxY(bounds);
    if (!NSEqualRects(bounds, screen.frame)) return false;
    for (NSScreen *s in NSScreen.screens) {
        if (s == screen) continue;
        NSRect a = s.frame, b = screen.frame;
        double dx = MAX(NSMinX(a),NSMinX(b))-MIN(NSMaxX(a),NSMaxX(b));
        double dy = MAX(NSMinY(a),NSMinY(b))-MIN(NSMaxY(a),NSMaxY(b));
        if (dx<=0 && dy<=0 && (dx<0 || dy<0)) return false;
    }
    return true;
}

static void (^stopCameras)(void);

static OSStatus rescueKey(EventHandlerCallRef, EventRef event, void *) {
    EventHotKeyID key = {};
    GetEventParameter(event,kEventParamDirectObject,typeEventHotKeyID,nullptr,sizeof(key),nullptr,&key);
    if (key.signature != 'Prct') return eventNotHandledErr;
    if (key.id == 1) CameraCursor::center();
    else if (key.id == 2 && stopCameras) stopCameras();
    else return eventNotHandledErr;
    return noErr;
}

static NSWindow *makeWindow(NSScreen *screen, NSString *name) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:screen.frame
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.level = NSStatusWindowLevel;
    window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorIgnoresCycle;
    window.ignoresMouseEvents = YES;
    CameraView *card = [[CameraView alloc] initWithFrame:NSMakeRect(0,0,screen.frame.size.width,screen.frame.size.height)];
    card.sourceName = name;
    window.contentView = card;
    [window setFrame:screen.frame display:NO];
    if (window.screen != screen) return nil;
    [window orderFrontRegardless];
    [window display];
    return window;
}

static bool testToast() {
    __block bool pressed = false;
    Toast *toast = [Toast showText:@"Self-test" button:@"Stop Camera" action:^{ pressed = true; }
                              near:NSEvent.mouseLocation duration:5];
    if (!toast.panel.visible || toast.panel.keyWindow || Toast.current != toast) return false;
    [toast.button performClick:nil];
    return pressed && !toast.panel.visible && !Toast.current;
}

// Shown where the cursor lands after it is pushed out of a camera display. Clicks pass through.
static Toast *showCursorNote(CGPoint landed) {
    NSPoint point = NSMakePoint(landed.x, CGRectGetHeight(CGDisplayBounds(CGMainDisplayID())) - landed.y);
    Toast *toast = [Toast showText:@"Camera display — moved back" button:nil action:nil near:point duration:1.5];
    toast.panel.ignoresMouseEvents = YES;
    toast.panel.sharingType = NSWindowSharingNone;
    return toast;
}

static bool testCursorNote() {
    CGRect bounds = CGDisplayBounds(CGMainDisplayID());
    Toast *toast = showCursorNote(CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds)));
    bool ok = toast.panel.visible && toast.panel.ignoresMouseEvents && !toast.panel.keyWindow;
    [toast close];
    return ok && !toast.panel.visible;
}

static bool ready(Displays ids) {
    return isolated(target(ids.mac)) && isolated(target(ids.phone));
}

// Shows the warning mark next to the menu bar title for a few seconds whenever a
// camera newly fails. The tooltip keeps the reason for as long as it lasts.
@interface FailureAlert : NSObject
@property(weak) NSStatusBarButton *button;
- (void)showMac:(NSString *)mac phone:(NSString *)phone;
@end

@implementation FailureAlert {
    NSString *mac, *phone;
    NSTimer *timer;
}
- (void)showMac:(NSString *)macFailure phone:(NSString *)phoneFailure {
    // Compare per camera so a second failure still raises its own alert.
    BOOL fresh = (macFailure && ![macFailure isEqual:mac]) || (phoneFailure && ![phoneFailure isEqual:phone]);
    mac = macFailure;
    phone = phoneFailure;
    NSString *reason = mac && phone ? [NSString stringWithFormat:@"Mac: %@\niPhone: %@", mac, phone] : mac ?: phone;
    _button.toolTip = reason ?: @"Parachute";
    if (fresh) {
        [timer invalidate];
        _button.imagePosition = NSImageLeft;
        _button.image = glyph::templateImage(glyph::Warning, 18, @"Camera stopped");
        __weak FailureAlert *weakSelf = self;
        timer = [NSTimer scheduledTimerWithTimeInterval:4 repeats:NO block:^(NSTimer *) { [weakSelf clear]; }];
    } else if (!reason) {
        [self clear];
    }
}
- (void)clear {
    [timer invalidate];
    timer = nil;
    _button.image = nil;
}
@end

int main(int argc, char **argv) {
    const bool test = argc == 2 && std::strcmp(argv[1], "--self-test") == 0;
    if (argc > 1 && !test) {
        fprintf(stderr,"usage: %s [--self-test]\n",argv[0]);
        return 2;
    }
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app finishLaunching];
        Displays ids = {};
        NSObject *mac __attribute__((objc_precise_lifetime)) = createDisplay(@"Parachute Mac",1,&ids.mac);
        NSObject *phone __attribute__((objc_precise_lifetime)) = createDisplay(@"Parachute iPhone",2,&ids.phone);
        if (!mac || !phone || ids.mac == ids.phone) {
            fprintf(stderr,"Couldn't create the two virtual displays\n");
            return 1;
        }
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
        while ((!target(ids.mac) || !target(ids.phone)) && deadline.timeIntervalSinceNow>0) pump();
        if (!target(ids.mac) || !target(ids.phone) || !park(ids)) return 1;
        deadline = [NSDate dateWithTimeIntervalSinceNow:3];
        do { pump(); } while (!ready(ids) && deadline.timeIntervalSinceNow>0);
        if (!ready(ids)) { fprintf(stderr,"Couldn't place the virtual displays apart from other displays\n"); return 1; }
        NSWindow *macWindow = makeWindow(target(ids.mac),@"Mac");
        NSWindow *phoneWindow = makeWindow(target(ids.phone),@"iPhone");
        if (!macWindow || !phoneWindow) return 1;
        NSLog(@"Mac %u: %@, iPhone %u: %@",ids.mac,NSStringFromRect(macWindow.frame),ids.phone,NSStringFromRect(phoneWindow.frame));
        NSStatusItem *item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        item.menu = [NSMenu new];
        item.button.toolTip = @"Parachute";
        NSMenuItem *macItem = [item.menu addItemWithTitle:@"Mac" action:NULL keyEquivalent:@""];
        NSMenuItem *phoneItem = [item.menu addItemWithTitle:@"iPhone" action:NULL keyEquivalent:@""];
        macItem.submenu = [NSMenu new];
        phoneItem.submenu = [NSMenu new];
        NSScreen *main = NSScreen.screens.firstObject;
        Preview *macPreview = [[Preview alloc] initWithDisplay:(CameraView *)macWindow.contentView screen:main menu:macItem.submenu phone:NO];
        Preview *phonePreview = [[Preview alloc] initWithDisplay:(CameraView *)phoneWindow.contentView screen:main menu:phoneItem.submenu phone:YES];
        [macPreview addPairControls:item.menu other:phonePreview];
        [item.menu addItem:NSMenuItem.separatorItem];
        Intro *intro __attribute__((objc_precise_lifetime)) = [Intro new];
        [item.menu addItemWithTitle:@"Show Intro Again" action:@selector(show:) keyEquivalent:@""].target = intro;
        [item.menu addItemWithTitle:@"Quit Parachute" action:@selector(stop:) keyEquivalent:@""].target = app;
        FailureAlert *alert = [FailureAlert new];
        alert.button = item.button;
        void (^update)(void) = ^{
            macItem.state = macPreview.streaming ? NSControlStateValueOn : NSControlStateValueOff;
            phoneItem.state = phonePreview.streaming ? NSControlStateValueOn : NSControlStateValueOff;
            NSString *mac = cameraStateTitle(macPreview.state);
            NSString *phone = cameraStateTitle(phonePreview.state);
            item.button.toolTip = [NSString stringWithFormat:@"Mac — %@\niPhone — %@", mac, phone];
            item.button.image = glyph::templateImage(macPreview.streaming || phonePreview.streaming ? glyph::ParachuteLive : glyph::Parachute,
                18, [NSString stringWithFormat:@"Parachute, Mac %@, iPhone %@", mac, phone]);
            [alert showMac:macPreview.failureReason phone:phonePreview.failureReason];
        };
        [macPreview onChange:update];
        [phonePreview onChange:update];
        update();
        printf("Virtual displays ready\n");
        fflush(stdout);
        BOOL ok = YES;
        if (test) {
            NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
            CameraCursor check{ids.mac,ids.phone};
            check.remember(CGMainDisplayID(),CGPointZero);
            for (int i=0; i<20; ++i) check.remember(CGMainDisplayID(),CGPointZero);
            bool backedOff = check.idle();
            check.remember(CGMainDisplayID(),CGPointMake(1,0));
            ok = backedOff && !check.idle() && check.excluded(ids.mac) && check.excluded(ids.phone) && !check.excluded(CGMainDisplayID())
                && [macPreview testPair:phonePreview] && [macPreview testModes] && [phonePreview testModes]
                && macPreview.state == CameraState::Off && phonePreview.state == CameraState::Off
                && testToast() && [intro testLayout] && testCursorNote()
                && [front isEqual:NSWorkspace.sharedWorkspace.frontmostApplication]
                && macWindow.visible && phoneWindow.visible && macWindow.screen == target(ids.mac) && phoneWindow.screen == target(ids.phone);
            printf("Self-test: %s\n",ok ? "PASS" : "FAIL");
        } else {
            if (Intro.firstLaunch) [intro show:nil];
            [intro showOnReopen];
            __block CameraCursor cursor{ids.mac,ids.phone};
            dispatch_queue_t queue = dispatch_queue_create("Parachute.cursor",DISPATCH_QUEUE_SERIAL);
            dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,queue);
            dispatch_source_set_timer(timer,DISPATCH_TIME_NOW,25*NSEC_PER_MSEC,3*NSEC_PER_MSEC);
            __weak dispatch_source_t weakTimer = timer;
            dispatch_source_set_event_handler(timer, ^{
                bool wasIdle = cursor.idle();
                if (cursor.sample()) {
                    CGPoint landed = cursor.landed;
                    dispatch_async(dispatch_get_main_queue(), ^{ showCursorNote(landed); });
                }
                if (cursor.idle() == wasIdle) return;
                dispatch_source_t source = weakTimer;
                int64_t interval = (cursor.idle() ? 200 : 25) * NSEC_PER_MSEC;
                if (source) dispatch_source_set_timer(source,dispatch_time(DISPATCH_TIME_NOW,interval),
                                                      interval,3*NSEC_PER_MSEC);
            });
            dispatch_resume(timer);
            EventHotKeyRef hotKey = nullptr, stopKey = nullptr;
            EventHandlerRef handler = nullptr;
            EventTypeSpec type = {kEventClassKeyboard,kEventHotKeyPressed};
            EventHotKeyID key = {'Prct',1}, stop = {'Prct',2};
            // An open menu would otherwise keep showing the cameras as running.
            stopCameras = ^{
                for (NSMenu *menu in @[macItem.submenu, phoneItem.submenu, item.menu])
                    [menu cancelTrackingWithoutAnimation];
                [macPreview stopBoth:nil];
            };
            if (!InstallApplicationEventHandler(rescueKey,1,&type,nullptr,&handler)) {
                RegisterEventHotKey(kVK_ANSI_R,controlKey|optionKey|cmdKey,key,GetApplicationEventTarget(),0,&hotKey);
                RegisterEventHotKey(kVK_ANSI_P,controlKey|optionKey|cmdKey,stop,GetApplicationEventTarget(),0,&stopKey);
            }
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification
                object:nil queue:nil usingBlock:^(NSNotification *) {
                    if (!target(ids.mac) || !target(ids.phone) || macWindow.screen != target(ids.mac) || phoneWindow.screen != target(ids.phone)) {
                        [macWindow orderOut:nil];
                        [phoneWindow orderOut:nil];
                        stopRunLoop();
                        return;
                    }
                    [macWindow setFrame:macWindow.screen.frame display:YES];
                    [phoneWindow setFrame:phoneWindow.screen.frame display:YES];
                    [macPreview updateScreen:NSScreen.screens.firstObject];
                    [phonePreview updateScreen:NSScreen.screens.firstObject];
                }];
            signal(SIGINT, SIG_IGN);
            dispatch_source_t interrupt = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, dispatch_get_main_queue());
            dispatch_source_set_event_handler(interrupt, ^{ stopRunLoop(); });
            dispatch_resume(interrupt);
            [app run];
            dispatch_source_cancel(timer);
            dispatch_sync(queue, ^{});
            if (hotKey) UnregisterEventHotKey(hotKey);
            if (stopKey) UnregisterEventHotKey(stopKey);
            stopCameras = nil;
            if (handler) RemoveEventHandler(handler);
            dispatch_source_cancel(interrupt);
            [NSNotificationCenter.defaultCenter removeObserver:observer];
        }
        [macWindow orderOut:nil];
        [phoneWindow orderOut:nil];
        [macPreview close];
        [phonePreview close];
        [NSStatusBar.systemStatusBar removeStatusItem:item];
        return ok ? 0 : 1;
    }
}
