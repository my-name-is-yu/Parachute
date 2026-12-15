#import <Carbon/Carbon.h>
#include "Cursor.hpp"
#import "Glyphs.h"
#import "Preview.h"
#import "Toast.h"
#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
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

// Registers the app bundle itself as a login item. The menu row reads the
// status each time the menu opens, so changes made in System Settings show up.
@interface LoginItem : NSObject <NSMenuItemValidation>
@end
@implementation LoginItem
- (void)toggleLogin:(NSMenuItem *)sender {
    SMAppService *service = SMAppService.mainAppService;
    BOOL turnOn = service.status != SMAppServiceStatusEnabled;
    NSError *error = nil;
    BOOL ok = turnOn ? [service registerAndReturnError:&error] : [service unregisterAndReturnError:&error];
    if (turnOn && service.status == SMAppServiceStatusRequiresApproval) {
        [SMAppService openSystemSettingsLoginItems];
        return;
    }
    if (ok) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = turnOn ? @"Couldn't turn on Launch at Login." : @"Couldn't turn off Launch at Login.";
    alert.informativeText = error.localizedDescription ?: @"";
    [NSApp activateIgnoringOtherApps:YES];
    [alert runModal];
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    item.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled
        ? NSControlStateValueOn : NSControlStateValueOff;
    return YES;
}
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

static OSStatus rescueKey(EventHandlerCallRef, EventRef event, void *) {
    EventHotKeyID key = {};
    GetEventParameter(event,kEventParamDirectObject,typeEventHotKeyID,nullptr,sizeof(key),nullptr,&key);
    if (key.signature != 'Prct' || key.id != 1) return eventNotHandledErr;
    CameraCursor::center();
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

// A camera that is not running reads Off, or Not Found where the machine has none.
static bool stopped(CameraState state) {
    return state == CameraState::Off || state == CameraState::NotFound;
}

static bool ready(Displays ids) {
    return isolated(target(ids.mac)) && isolated(target(ids.phone));
}

// True when row sits in the same group as quit, above it.
static bool inLastGroup(NSMenu *menu, NSMenuItem *row, NSMenuItem *quit) {
    NSInteger i = [menu indexOfItem:row], end = [menu indexOfItem:quit];
    if (i < 0 || i >= end) return false;
    for (; i < end; ++i) if ([menu itemAtIndex:i].separatorItem) return false;
    return true;
}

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
        NSStatusItem *item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
        item.menu = [NSMenu new];
        item.button.toolTip = @"Parachute";
        NSScreen *main = NSScreen.screens.firstObject;
        Preview *macPreview = [[Preview alloc] initWithDisplay:(CameraView *)macWindow.contentView screen:main menu:item.menu phone:NO];
        Preview *phonePreview = [[Preview alloc] initWithDisplay:(CameraView *)phoneWindow.contentView screen:main menu:item.menu phone:YES];
        [macPreview addPairControls:item.menu other:phonePreview];
        [item.menu addItem:NSMenuItem.separatorItem];
        LoginItem *login __attribute__((objc_precise_lifetime)) = [LoginItem new];
        NSMenuItem *loginRow = [item.menu addItemWithTitle:@"Launch at Login" action:@selector(toggleLogin:) keyEquivalent:@""];
        loginRow.target = login;
        NSMenuItem *quitRow = [item.menu addItemWithTitle:@"Quit Parachute" action:@selector(stop:) keyEquivalent:@"q"];
        quitRow.target = app;
        void (^update)(void) = ^{
            int count = macPreview.streaming + phonePreview.streaming;
            item.button.image = glyph::templateImage(count ? glyph::ParachuteLive : glyph::Parachute, 18,
                                                     count ? @"Parachute, camera live" : @"Parachute");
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
                && [login validateMenuItem:loginRow] && inLastGroup(item.menu,loginRow,quitRow)
                && [macPreview testPair:phonePreview] && [macPreview testModes] && [phonePreview testModes]
                && stopped(macPreview.state) && stopped(phonePreview.state)
                && testToast()
                && [front isEqual:NSWorkspace.sharedWorkspace.frontmostApplication]
                && macWindow.visible && phoneWindow.visible && macWindow.screen == target(ids.mac) && phoneWindow.screen == target(ids.phone);
            printf("Self-test: %s\n",ok ? "PASS" : "FAIL");
        } else {
            __block CameraCursor cursor{ids.mac,ids.phone};
            dispatch_queue_t queue = dispatch_queue_create("Parachute.cursor",DISPATCH_QUEUE_SERIAL);
            dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,queue);
            dispatch_source_set_timer(timer,DISPATCH_TIME_NOW,25*NSEC_PER_MSEC,3*NSEC_PER_MSEC);
            __weak dispatch_source_t weakTimer = timer;
            dispatch_source_set_event_handler(timer, ^{
                bool wasIdle = cursor.idle();
                cursor.sample();
                if (cursor.idle() == wasIdle) return;
                dispatch_source_t source = weakTimer;
                int64_t interval = (cursor.idle() ? 200 : 25) * NSEC_PER_MSEC;
                if (source) dispatch_source_set_timer(source,dispatch_time(DISPATCH_TIME_NOW,interval),
                                                      interval,3*NSEC_PER_MSEC);
            });
            dispatch_resume(timer);
            EventHotKeyRef hotKey = nullptr;
            EventHandlerRef handler = nullptr;
            EventTypeSpec type = {kEventClassKeyboard,kEventHotKeyPressed};
            EventHotKeyID key = {'Prct',1};
            if (!InstallApplicationEventHandler(rescueKey,1,&type,nullptr,&handler))
                RegisterEventHotKey(kVK_ANSI_R,controlKey|optionKey|cmdKey,key,GetApplicationEventTarget(),0,&hotKey);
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
