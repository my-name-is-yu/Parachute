#import "VirtualWindows.h"
#import "ChromeRelay.h"
#import <ApplicationServices/ApplicationServices.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <dlfcn.h>

static NSString *const DisplayReconfigured = @"ParachuteDisplayReconfigured";
static NSString *const ChromeBundle = @"com.google.Chrome";
static constexpr AEEventClass WorkspaceEvents = 'Prch';
static constexpr AEEventID OpenBackgroundTab = 'OTab';

static NSString *scriptString(NSString *value) {
    value = [value stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    return [NSString stringWithFormat:@"\"%@\"", [value stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
}

static NSAppleEventDescriptor *chromeScript(NSString *body) {
    NSString *source = [NSString stringWithFormat:
        @"with timeout of 2 seconds\ntell application id \"%@\"\n%@\nend tell\nend timeout", ChromeBundle, body];
    return [[[NSAppleScript alloc] initWithSource:source] executeAndReturnError:nil];
}

static NSDictionary<NSArray *, NSArray *> *chromeLayout(void) {
    NSAppleEventDescriptor *layout = chromeScript(
        @"set rows to {}\nrepeat with w in windows\n"
         "if mode of w is not \"normal\" then error \"Private windows cannot be restored.\"\n"
         "set end of rows to {id of w, given name of w, URL of every tab of w, bounds of w as list}\n"
         "end repeat\nreturn rows");
    if (!layout) return nil;
    NSMutableDictionary *windows = [NSMutableDictionary dictionary];
    for (NSInteger i = 1; i <= layout.numberOfItems; ++i) {
        NSAppleEventDescriptor *row = [layout descriptorAtIndex:i];
        NSString *identifier = [row descriptorAtIndex:1].stringValue;
        NSAppleEventDescriptor *urls = [row descriptorAtIndex:3];
        NSAppleEventDescriptor *bounds = [row descriptorAtIndex:4];
        if (!identifier.length || !urls.numberOfItems || bounds.numberOfItems != 4) return nil;
        NSMutableArray *key = [NSMutableArray arrayWithObject:[row descriptorAtIndex:2].stringValue ?: @""];
        for (NSInteger j = 1; j <= urls.numberOfItems; ++j)
            [key addObject:[urls descriptorAtIndex:j].stringValue ?: @""];
        if (windows[key]) return nil;
        NSMutableArray *frame = [NSMutableArray array];
        for (NSInteger j = 1; j <= 4; ++j) {
            NSAppleEventDescriptor *coordinate = [[bounds descriptorAtIndex:j] coerceToDescriptorType:typeSInt32];
            if (!coordinate) return nil;
            [frame addObject:@(coordinate.int32Value)];
        }
        windows[[key copy]] = @[identifier, frame];
    }
    return windows;
}

static void displayReconfigured(CGDirectDisplayID display, CGDisplayChangeSummaryFlags flags, void *) {
    if (flags & kCGDisplayBeginConfigurationFlag) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:DisplayReconfigured object:@(display)
            userInfo:@{@"flags": @(flags)}];
    });
}

static id attribute(AXUIElementRef element, CFStringRef key) {
    CFTypeRef value = nullptr;
    AXUIElementCopyAttributeValue(element, key, &value);
    return CFBridgingRelease(value);
}

static bool getValue(id value, AXValueType type, void *out) {
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXValueGetTypeID() &&
        AXValueGetValue((__bridge AXValueRef)value, type, out);
}

static bool windowFrame(AXUIElementRef window, CGRect &frame) {
    return getValue(attribute(window, kAXPositionAttribute), kAXValueTypeCGPoint, &frame.origin) &&
        getValue(attribute(window, kAXSizeAttribute), kAXValueTypeCGSize, &frame.size);
}

static AXError moveWindow(AXUIElementRef window, CGPoint point) {
    AXValueRef value = AXValueCreate(kAXValueTypeCGPoint, &point);
    AXError status = AXUIElementSetAttributeValue(window, kAXPositionAttribute, value);
    CFRelease(value);
    return status;
}

static AXError resizeWindow(AXUIElementRef window, CGSize size) {
    AXValueRef value = AXValueCreate(kAXValueTypeCGSize, &size);
    AXError status = AXUIElementSetAttributeValue(window, kAXSizeAttribute, value);
    CFRelease(value);
    return status;
}

static CGRect serverFrame(NSDictionary *info) {
    CGRect frame;
    NSDictionary *bounds = info[(id)kCGWindowBounds];
    return bounds && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &frame)
        ? frame : CGRectNull;
}

static NSArray<NSNumber *> *frameValues(CGRect frame) {
    return @[@(frame.origin.x), @(frame.origin.y), @(frame.size.width), @(frame.size.height)];
}

static CGRect chromeLayoutFrame(NSArray *edges) {
    return CGRectMake([edges[0] doubleValue], [edges[1] doubleValue],
        [edges[2] doubleValue] - [edges[0] doubleValue], [edges[3] doubleValue] - [edges[1] doubleValue]);
}

static NSArray<NSDictionary *> *chromeWindowInfos(pid_t pid) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
    return [windows filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *info, NSDictionary *) {
        return [info[(id)kCGWindowOwnerPID] intValue] == pid && ![info[(id)kCGWindowLayer] intValue];
    }]];
}

static NSDictionary *windowInfo(CGWindowID identifier) {
    NSArray *items = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, identifier));
    for (NSDictionary *info in items)
        if ([info[(id)kCGWindowNumber] unsignedIntValue] == identifier) return info;
    return nil;
}

static void *skySymbol(const char *symbol) {
    static void *library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
    return library ? dlsym(library, symbol) : nullptr;
}

static CGWindowID windowIdentifier(AXUIElementRef window) {
    using Get = AXError (*)(AXUIElementRef, CGWindowID *);
    static auto get = reinterpret_cast<Get>(dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow"));
    CGWindowID identifier = kCGNullWindowID;
    return get && get(window, &identifier) == kAXErrorSuccess ? identifier : kCGNullWindowID;
}

static id newWindowMenuItem(AXUIElementRef app) {
    id bar = attribute(app, kAXMenuBarAttribute);
    if (!bar) return nil;
    for (id heading in attribute((__bridge AXUIElementRef)bar, kAXChildrenAttribute)) {
        if (![attribute((__bridge AXUIElementRef)heading, kAXTitleAttribute) isEqual:@"File"]) continue;
        for (id menu in attribute((__bridge AXUIElementRef)heading, kAXChildrenAttribute))
            for (id item in attribute((__bridge AXUIElementRef)menu, kAXChildrenAttribute)) {
                AXUIElementRef element = (__bridge AXUIElementRef)item;
                NSString *title = attribute(element, kAXTitleAttribute);
                if ([attribute(element, kAXEnabledAttribute) boolValue] &&
                    ([title isEqual:@"New Window"] || [title isEqual:@"New Finder Window"] || [title isEqual:@"New"]))
                    return item;
            }
    }
    return nil;
}

static bool setWindowAlpha(CGWindowID identifier, float alpha) {
    using Connection = uint32_t (*)();
    using Set = int (*)(uint32_t, CGWindowID, float);
    static auto connection = reinterpret_cast<Connection>(skySymbol("CGSMainConnectionID"));
    static auto set = reinterpret_cast<Set>(skySymbol("SLSSetWindowAlpha"));
    return connection && set && set(connection(), identifier, alpha) == 0;
}

static NSArray<NSNumber *> *windowSpaces(CGWindowID identifier) {
    using Connection = uint32_t (*)();
    using Copy = CFArrayRef (*)(uint32_t, int, CFArrayRef);
    auto connection = reinterpret_cast<Connection>(skySymbol("CGSMainConnectionID"));
    auto copy = reinterpret_cast<Copy>(skySymbol("SLSCopySpacesForWindows"));
    if (!connection || !copy) return nil;
    return CFBridgingRelease(copy(connection(), 0x7, (__bridge CFArrayRef)@[@(identifier)]));
}

static void moveToSpace(CGWindowID identifier, NSNumber *space) {
    using Connection = uint32_t (*)();
    using Move = void (*)(uint32_t, CFArrayRef, uint64_t);
    auto connection = reinterpret_cast<Connection>(skySymbol("CGSMainConnectionID"));
    auto move = reinterpret_cast<Move>(skySymbol("SLSMoveWindowsToManagedSpace"));
    if (connection && move) move(connection(), (__bridge CFArrayRef)@[@(identifier)], space.unsignedLongLongValue);
}

static NSNumber *currentDisplaySpace(CGDirectDisplayID display) {
    using Connection = uint32_t (*)();
    using Copy = CFArrayRef (*)(uint32_t);
    auto connection = reinterpret_cast<Connection>(skySymbol("CGSMainConnectionID"));
    auto copy = reinterpret_cast<Copy>(skySymbol("SLSCopyManagedDisplaySpaces"));
    if (!connection || !copy) return nil;
    CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(display);
    if (!uuid) return nil;
    NSString *identifier = CFBridgingRelease(CFUUIDCreateString(nullptr, uuid));
    CFRelease(uuid);
    NSArray<NSDictionary *> *displays = CFBridgingRelease(copy(connection()));
    for (NSDictionary *row in displays)
        if ([row[@"Display Identifier"] caseInsensitiveCompare:identifier] == NSOrderedSame &&
            row[@"Display Identifier"])
            return row[@"Current Space"][@"id64"];
    return nil;
}

static NSArray *inactiveParkFocus(pid_t target) {
    pid_t front = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    if (front <= 0 || front == target || front == getpid()) return nil;
    AXUIElementRef app = AXUIElementCreateApplication(front);
    AXUIElementSetMessagingTimeout(app, .15);
    id focused = attribute(app, kAXFocusedWindowAttribute);
    CFRelease(app);
    CGWindowID identifier = focused ? windowIdentifier((__bridge AXUIElementRef)focused) : 0;
    if (!identifier || NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != front) return nil;
    using Connection = uint32_t (*)();
    using Copy = CFStringRef (*)(uint32_t);
    auto connection = reinterpret_cast<Connection>(skySymbol("CGSMainConnectionID"));
    auto copy = reinterpret_cast<Copy>(skySymbol("SLSCopyActiveMenuBarDisplayIdentifier"));
    NSString *menuBar = connection && copy ? CFBridgingRelease(copy(connection())) : nil;
    return menuBar.length ? @[@(front), @(identifier), menuBar] : nil;
}

@interface ParkedWindow : NSObject
@property(nonatomic) CGWindowID identifier;
@property(nonatomic) pid_t pid;
@property(nonatomic) id element;
@property(nonatomic) NSString *title;
@property(nonatomic) CGRect original;
@property(nonatomic) NSArray<NSNumber *> *spaces;
@property(nonatomic) NSPanel *panel;
@property(nonatomic) NSImageView *imageView;
@property(nonatomic) NSTextField *caption;
@property(nonatomic) BOOL capturing;
@property(nonatomic) BOOL contained;
@property(nonatomic) BOOL automatic;
@property(nonatomic) BOOL requested;
@property(nonatomic) NSArray *inactiveParkFocus;
@property(nonatomic) NSNumber *hiddenAlpha;
@property(nonatomic) NSString *spareTabReference;
@property(nonatomic) NSString *relayRegistration;
@property(nonatomic) NSNumber *chromeWindow;
@property(nonatomic) CGRect relayAXFrame;
@property(nonatomic) NSTimeInterval relayAXReadAt;
@end
@implementation ParkedWindow
@end

@interface WindowCreation : NSObject
@property(nonatomic) NSRunningApplication *app;
@property(nonatomic) NSRunningApplication *previousApp;
@property(nonatomic) id previousWindow;
@property(nonatomic) id element;
@property(nonatomic) NSSet<NSNumber *> *existing;
@end
@implementation WindowCreation
@end

@interface VirtualWindows () <NSApplicationDelegate>
- (void)windowCreated:(id)element observer:(id)observer retries:(NSUInteger)retries;
@end

static void windowCreated(AXObserverRef observer, AXUIElementRef window, CFStringRef, void *context) {
    [(__bridge VirtualWindows *)context windowCreated:(__bridge id)window observer:(__bridge id)observer retries:4];
}

@implementation VirtualWindows {
    NSObject *(^_factory)(CGDirectDisplayID *);
    NSArray<NSNumber *> *_cameraDisplays;
    NSObject *_display;
    CGDirectDisplayID _displayID;
    NSMutableDictionary<NSNumber *, ParkedWindow *> *_parked;
    NSMutableDictionary<NSNumber *, id> *_windowObservers;
    NSTimer *_timer;
    NSString *_status;
    ParkedWindow *_pending;
    NSWindow *_picker;
    NSPopUpButton *_choices;
    WindowCreation *_creation;
    BOOL _observingDisplays;
    ChromeRelay *_chromeRelay;
    NSMutableSet<ParkedWindow *> *_chromeTargets;
    BOOL _chromeRelaunching;
    NSMutableDictionary<NSArray *, ParkedWindow *> *_relaunchParked;
    ParkedWindow *_chromePlacement;
    BOOL _chromePlacementRunning;
}

- (instancetype)initWithDisplayFactory:(NSObject *(^)(CGDirectDisplayID *))factory
                          cameraDisplays:(NSArray<NSNumber *> *)cameraDisplays {
    if (!(self = [super init])) return nil;
    _factory = [factory copy];
    _cameraDisplays = [cameraDisplays copy];
    _parked = [NSMutableDictionary dictionary];
    _chromeTargets = [NSMutableSet set];
    _windowObservers = [NSMutableDictionary dictionary];
    _menu = [NSMenu new];
    _menu.delegate = self;
    [NSAppleEventManager.sharedAppleEventManager setEventHandler:self
        andSelector:@selector(openBackgroundTab:reply:) forEventClass:WorkspaceEvents andEventID:OpenBackgroundTab];
    _observingDisplays = CGDisplayRegisterReconfigurationCallback(displayReconfigured, nullptr) == kCGErrorSuccess;
    if (_observingDisplays)
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(displayChanged:)
            name:DisplayReconfigured object:nil];
    __weak VirtualWindows *weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:.5 repeats:YES block:^(NSTimer *) {
        [weakSelf refresh];
    }];
    return self;
}

- (void)dealloc {
    [NSAppleEventManager.sharedAppleEventManager removeEventHandlerForEventClass:WorkspaceEvents andEventID:OpenBackgroundTab];
    [_timer invalidate];
    for (id observer in _windowObservers.allValues)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource((__bridge AXObserverRef)observer), kCFRunLoopCommonModes);
    if (_observingDisplays) CGDisplayRemoveReconfigurationCallback(displayReconfigured, nullptr);
}

- (void)watchWindowsOfPID:(pid_t)pid {
    if (_windowObservers[@(pid)]) return;
    AXObserverRef observer = nullptr;
    if (AXObserverCreate(pid, windowCreated, &observer) != kAXErrorSuccess) return;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXError status = AXObserverAddNotification(observer, app, kAXWindowCreatedNotification, (__bridge void *)self);
    CFRelease(app);
    if (status == kAXErrorSuccess) {
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), kCFRunLoopCommonModes);
        _windowObservers[@(pid)] = CFBridgingRelease(observer);
    } else {
        CFRelease(observer);
    }
}

- (void)removeParkedWindow:(ParkedWindow *)record {
    [self removeChromeTarget:record];
    [record.panel orderOut:nil];
    [_parked removeObjectForKey:@(record.identifier)];
    for (ParkedWindow *other in _parked.allValues)
        if (other.pid == record.pid) return;
    id observer = _windowObservers[@(record.pid)];
    if (!observer) return;
    CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource((__bridge AXObserverRef)observer), kCFRunLoopCommonModes);
    [_windowObservers removeObjectForKey:@(record.pid)];
}

- (void)windowCreated:(id)element observer:(id)observer retries:(NSUInteger)retries {
    AXUIElementRef window = (__bridge AXUIElementRef)element;
    pid_t pid = 0;
    if (AXUIElementGetPid(window, &pid) != kAXErrorSuccess ||
        _windowObservers[@(pid)] != observer ||
        _creation.app.processIdentifier == pid || _chromePlacement.pid == pid ||
        ![attribute(window, kAXSubroleAttribute) isEqual:(__bridge NSString *)kAXStandardWindowSubrole] ||
        [attribute(window, kAXModalAttribute) boolValue]) return;
    BOOL hasSession = NO;
    for (ParkedWindow *record in _parked.allValues)
        if (record.pid == pid && record.contained) { hasSession = YES; break; }
    if (!hasSession) return;
    CGWindowID identifier = windowIdentifier(window);
    NSDictionary *info = identifier ? windowInfo(identifier) : nil;
    CGRect frame = serverFrame(info);
    if (_parked[@(identifier)] || (info && ([info[(id)kCGWindowOwnerPID] intValue] != pid ||
        [info[(id)kCGWindowLayer] intValue]))) return;
    CGRect actual;
    if (CGRectIsEmpty(frame) || !windowFrame(window, actual) || !CGRectEqualToRect(frame, actual)) {
        if (retries) {
            __weak VirtualWindows *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                [weakSelf windowCreated:element observer:observer retries:retries - 1];
            });
        }
        return;
    }
    if (CGRectContainsRect(CGDisplayBounds(_displayID), frame)) return;
    ParkedWindow *record = [ParkedWindow new];
    record.identifier = identifier;
    record.pid = pid;
    record.element = element;
    record.automatic = YES;
    record.title = [self titleForWindow:window info:info];
    [self parkWindow:record afterDisplaySetup:NO];
}

- (NSString *)titleForWindow:(AXUIElementRef)window info:(NSDictionary *)info {
    NSString *title = attribute(window, kAXTitleAttribute);
    return [NSString stringWithFormat:@"%@ — %@", info[(id)kCGWindowOwnerName] ?: @"App",
                       title.length ? title : @"Untitled window"];
}
- (CGDirectDisplayID)displayID { return _displayID; }

- (NSMenuItem *)add:(NSString *)title action:(SEL)action to:(NSMenu *)menu object:(id)object {
    NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:@""];
    item.target = action ? self : nil;
    item.representedObject = object;
    return item;
}

- (BOOL)isolated:(BOOL)log {
    BOOL active = _displayID && CGDisplayIsActive(_displayID);
    BOOL main = _displayID && CGDisplayIsMain(_displayID);
    BOOL mirrored = _displayID && CGDisplayIsInMirrorSet(_displayID);
    uint32_t count = 0;
    CGDirectDisplayID displays[32];
    CGError status = CGGetActiveDisplayList(32, displays, &count);
    CGRect bounds = _displayID ? CGDisplayBounds(_displayID) : CGRectNull;
    BOOL listed = NO;
    CGDirectDisplayID overlap = 0;
    for (uint32_t i = 0; !status && i < count; ++i) {
        if (displays[i] == _displayID) listed = YES;
        else if (!CGRectIsEmpty(CGRectIntersection(bounds, CGDisplayBounds(displays[i])))) overlap = displays[i];
    }
    if (log) NSLog(@"Workspace isolation id=%u active=%d main=%d mirror=%d overlap=%u bounds=%@ displayList=%d/%u",
        _displayID, active, main, mirrored, overlap, NSStringFromRect(bounds), status, count);
    return active && listed && !main && !mirrored && !overlap && !CGRectIsEmpty(bounds) && !status && count < 32;
}

- (void)displayChanged:(NSNotification *)notification {
    if (!_pending || [notification.object unsignedIntValue] != _displayID) return;
    NSLog(@"Workspace reconfiguration id=%@ flags=%@", notification.object, notification.userInfo[@"flags"]);
    if (![self isolated:YES]) return;
    ParkedWindow *record = _pending;
    _pending = nil;
    [self parkWindow:record afterDisplaySetup:YES];
}

- (NSArray<ParkedWindow *> *)candidates {
    NSArray *listed = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    NSMutableDictionary<NSNumber *, NSArray *> *windowsByOwner = [NSMutableDictionary dictionary];
    NSMutableArray *choices = [NSMutableArray array];
    for (NSDictionary *info in listed) {
        NSNumber *owner = info[(id)kCGWindowOwnerPID];
        NSNumber *identifier = info[(id)kCGWindowNumber];
        if (!owner || !identifier || owner.intValue == getpid() || [info[(id)kCGWindowLayer] intValue] || _parked[identifier])
            continue;
        NSArray *windows = windowsByOwner[owner];
        if (!windows) {
            AXUIElementRef app = AXUIElementCreateApplication(owner.intValue);
            AXUIElementSetMessagingTimeout(app, .15);
            windows = attribute(app, kAXWindowsAttribute) ?: @[];
            CFRelease(app);
            windowsByOwner[owner] = windows;
        }
        CGRect frame = serverFrame(info);
        if (CGRectIsNull(frame)) continue;
        bool onUserDisplay = false;
        for (NSScreen *screen in NSScreen.screens) {
            NSNumber *number = screen.deviceDescription[@"NSScreenNumber"];
            if (number.unsignedIntValue != _displayID && ![_cameraDisplays containsObject:number] &&
                CGRectIntersectsRect(frame, CGDisplayBounds(number.unsignedIntValue))) onUserDisplay = true;
        }
        if (!onUserDisplay) continue;
        id matched = nil;
        for (id candidate in windows) {
            AXUIElementRef window = (__bridge AXUIElementRef)candidate;
            CGRect actual;
            Boolean movable = false;
            if (!windowFrame(window, actual) || !CGRectEqualToRect(actual, frame) ||
                AXUIElementIsAttributeSettable(window, kAXPositionAttribute, &movable) || !movable) continue;
            if (matched) { matched = nil; break; }
            matched = candidate;
        }
        if (!matched) continue;
        ParkedWindow *candidate = [ParkedWindow new];
        candidate.element = matched;
        candidate.pid = owner.intValue;
        candidate.identifier = identifier.unsignedIntValue;
        candidate.title = [self titleForWindow:(__bridge AXUIElementRef)matched info:info];
        [choices addObject:candidate];
    }
    return choices;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    if (!AXIsProcessTrusted()) [self add:@"Allow Accessibility Access…" action:@selector(requestAccessibility:) to:menu object:nil];
    else {
        [self add:@"Park a Window" action:@selector(showPicker:) to:menu object:nil];
        NSArray<ParkedWindow *> *choices = [self candidates];
        pid_t foreground = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
        NSMenu *inactive = [NSMenu new];
        for (ParkedWindow *candidate in choices)
            if (foreground > 0 && foreground != getpid() && candidate.pid != foreground)
                [self add:candidate.title action:@selector(parkInactive:) to:inactive object:candidate];
        if (inactive.numberOfItems)
            [self add:@"Park Inactive Window" action:NULL to:menu object:nil].submenu = inactive;
        if (_chromeRelay && !_chromePlacement) {
            NSMenu *chrome = [NSMenu new];
            for (ParkedWindow *candidate in choices)
                if ([self supportsBrowserTabs:candidate])
                    [self add:candidate.title action:@selector(parkChrome:) to:chrome object:candidate];
            if (chrome.numberOfItems) [self add:@"Park Chrome Window (5s delay)" action:NULL to:menu object:nil].submenu = chrome;
        }
        NSMenu *creator = [NSMenu new];
        NSArray<NSRunningApplication *> *apps = [NSWorkspace.sharedWorkspace.runningApplications
            sortedArrayUsingComparator:^NSComparisonResult(NSRunningApplication *a, NSRunningApplication *b) {
                return [(a.localizedName ?: @"") localizedStandardCompare:(b.localizedName ?: @"")];
            }];
        for (NSRunningApplication *app in apps)
            if (app.processIdentifier != getpid() && app.activationPolicy == NSApplicationActivationPolicyRegular &&
                app.localizedName.length)
                [self add:app.localizedName action:_creation ? NULL : @selector(createWindow:) to:creator object:app];
        if (!creator.numberOfItems) [self add:@"No running apps" action:NULL to:creator object:nil];
        [self add:@"New Virtual Window" action:NULL to:menu object:nil].submenu = creator;
    }
    if (_status.length) [self add:_status action:NULL to:menu object:nil];
    for (ParkedWindow *record in _parked.allValues) {
        NSMenu *controls = [NSMenu new];
        [self add:record.panel.visible ? @"Hide Preview" : @"Show Preview" action:@selector(togglePreview:) to:controls object:record];
        if (record.contained && [self supportsBrowserTabs:record])
            [self add:record.spareTabReference ? @"Prepare Spare Tab Again" : @"Enable Tab Opening…"
                action:@selector(enableBrowserTabs:) to:controls object:record];
        if (_chromeRelay && record.contained && [self supportsBrowserTabs:record])
            [self add:[_chromeTargets containsObject:record] ? @"Disconnect Chrome Relay" : @"Register for Chrome Relay"
                action:@selector(selectChromeTarget:) to:controls object:record];
        if (record.chromeWindow && _chromeRelay)
            [self add:@"Restore Chrome Window (5s delay)" action:_chromePlacement ? NULL : @selector(restoreChrome:)
                to:controls object:record];
        [self add:record.chromeWindow ? @"Restore Window (Native)" : @"Restore Window"
            action:_chromePlacement == record ? NULL : @selector(restore:) to:controls object:record];
        NSString *title = record.contained ? record.title : [record.title stringByAppendingString:@" — placement changed"];
        [self add:title action:NULL to:menu object:nil].submenu = controls;
    }
    [menu addItem:NSMenuItem.separatorItem];
    if (_chromeRelay) {
        if ([self canRelaunchParkedChrome])
            [self add:@"Relaunch Chrome with Parked Windows…" action:@selector(relaunchParkedChrome:) to:menu object:nil];
        if (_chromeRelay.interruptedPlacement)
            [self add:@"Chrome placement interrupted — reconnect the extension to recover" action:NULL to:menu object:nil];
        if (_chromePlacement && !_chromePlacementRunning)
            [self add:@"Cancel Chrome Placement" action:@selector(cancelChromePlacement:) to:menu object:nil];
        [self add:@"Copy Chrome Relay Pairing" action:@selector(copyChromePairing:) to:menu object:nil];
        [self add:@"Stop Chrome Relay" action:@selector(stopChromeRelay:) to:menu object:nil];
    } else {
        [self add:@"Advanced: Set Up Chrome Relay…" action:@selector(setUpChromeRelay:) to:menu object:nil];
    }
}

- (void)selectChromeTarget:(NSMenuItem *)item {
    ParkedWindow *record = item.representedObject;
    if ([_chromeTargets containsObject:record]) [self removeChromeTarget:record];
    else if (_chromeTargets.count < 3) {
        record.relayRegistration = NSUUID.UUID.UUIDString;
        record.relayAXReadAt = 0;
        [_chromeTargets addObject:record];
    }
    else _status = @"Chrome Relay supports up to three windows";
}

- (void)removeChromeTarget:(ParkedWindow *)record {
    if (![_chromeTargets containsObject:record]) return;
    [_chromeTargets removeObject:record];
    [_chromeRelay removeTarget:@(record.identifier)];
}

- (NSArray<NSDictionary *> *)chromeTargets {
    if (!_chromeTargets.count) return @[];
    CGRect area = [self isolated:NO] ? CGDisplayBounds(_displayID) : CGRectNull;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSMutableArray<NSDictionary *> *targets = [NSMutableArray array];
    for (ParkedWindow *record in _chromeTargets) {
        if (_parked[@(record.identifier)] != record || _chromePlacement == record) continue;
        NSMutableDictionary *target = [@{@"window":@(record.identifier),
            @"registration":record.relayRegistration} mutableCopy];
        if (record.chromeWindow) target[@"chromeWindow"] = record.chromeWindow;
        NSDictionary *info = windowInfo(record.identifier);
        CGRect frame = serverFrame(info);
        if (record.contained && [info[(id)kCGWindowOwnerPID] intValue] == record.pid &&
            !CGRectIsEmpty(frame) && CGRectContainsRect(area, frame)) {
            target[@"bounds"] = @[@(frame.origin.x), @(frame.origin.y), @(frame.size.width), @(frame.size.height)];
            target[@"canBind"] = @(record.relayAXReadAt > 0 && now - record.relayAXReadAt < 1 &&
                CGRectEqualToRect(record.relayAXFrame, frame));
        }
        [targets addObject:target];
    }
    return targets;
}

- (void)copyChromePairing:(id)sender {
    NSString *pairing = _chromeRelay.pairing;
    if (!pairing) { _status = @"Chrome Relay listener is not ready"; return; }
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:pairing forType:NSPasteboardTypeString];
    _status = @"Paste the pairing in the extension options or a trusted proxy";
}

- (void)stopChromeRelay:(id)sender {
    [self cancelChromePlacement:nil];
    [_chromeRelay stop];
    _chromeRelay = nil;
    [_relaunchParked removeAllObjects];
    [_chromeTargets removeAllObjects];
    _status = nil;
}

- (void)cancelChromePlacement:(id)sender {
    if (!_chromePlacement || _chromePlacementRunning) return;
    _chromePlacement = nil;
    _status = @"Chrome placement canceled";
}

- (void)parkChrome:(NSMenuItem *)sender {
    [self scheduleChromePlacement:sender.representedObject restoring:NO];
}

- (void)restoreChrome:(NSMenuItem *)sender {
    [self scheduleChromePlacement:sender.representedObject restoring:YES];
}

- (void)scheduleChromePlacement:(ParkedWindow *)record restoring:(BOOL)restoring {
    if (!_chromeRelay || _chromePlacement || !record || _pending) return;
    if (!_display && _observingDisplays) _display = _factory(&_displayID);
    _chromePlacement = record;
    _status = @"Chrome placement in 5 seconds — return to Chrome";
    __weak VirtualWindows *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [weakSelf beginChromePlacement:record restoring:restoring];
    });
}

- (void)beginChromePlacement:(ParkedWindow *)record restoring:(BOOL)restoring {
    if (_chromePlacement != record) return;
    NSDictionary *info = windowInfo(record.identifier);
    CGRect source = serverFrame(info);
    CGRect actual;
    NSArray *spaces = windowSpaces(record.identifier);
    if (!_chromeRelay || ![self isolated:NO] || ![self supportsBrowserTabs:record] ||
        [info[(id)kCGWindowOwnerPID] intValue] != record.pid || ![info[(id)kCGWindowIsOnscreen] boolValue] ||
        !windowFrame((__bridge AXUIElementRef)record.element, actual) || !CGRectEqualToRect(actual, source) ||
        spaces.count != 1 || (restoring && (_parked[@(record.identifier)] != record || !record.contained)) ||
        (!restoring && (_parked[@(record.identifier)] || _chromeTargets.count >= 3))) {
        _chromePlacement = nil;
        _status = @"Chrome window unavailable — use the native park or restore action";
        return;
    }
    NSArray<NSDictionary *> *windows = chromeWindowInfos(record.pid);
    CGRect destination = record.original;
    if (!restoring) {
        record.original = source;
        record.spaces = spaces;
        CGRect area = CGDisplayBounds(_displayID);
        destination = (CGRect){CGPointMake(CGRectGetMinX(area) + 12, CGRectGetMinY(area) + 44), source.size};
        for (NSDictionary *window in windows) {
            if (!CGRectEqualToRect(serverFrame(window), destination)) continue;
            destination.origin.x += 32;
            destination.origin.y += 24;
        }
        if (!CGRectContainsRect(CGRectInset(area, 12, 12), destination)) {
            _chromePlacement = nil;
            _status = @"Window does not fit on the virtual display — use native parking";
            return;
        }
    }
    NSSet *known = [NSSet setWithArray:[windows valueForKey:(id)kCGWindowNumber]];
    CGRect recovery = restoring ? source : destination;
    NSMutableDictionary *job = [@{@"source":frameValues(source), @"destination":frameValues(destination),
        @"recovery":frameValues(recovery)} mutableCopy];
    if (restoring) job[@"chromeWindow"] = record.chromeWindow;
    [_chromeRelay removeTarget:@(record.identifier)];
    __weak VirtualWindows *weakSelf = self;
    if ([_chromeRelay transplant:job approveRecovery:^NSDictionary *{
        return [weakSelf verifyChromeRecovery:recovery];
    } completion:^(NSDictionary *result) {
        [weakSelf finishChromePlacement:record restoring:restoring destination:destination known:known result:result attempts:12];
    }]) {
        _chromePlacementRunning = YES;
        _status = @"Chrome placement in progress…";
    }
    else {
        _chromePlacement = nil;
        _status = @"Chrome Relay unavailable — use the native park or restore action";
    }
}

- (NSDictionary *)verifyChromeRecovery:(CGRect)frame {
    if (![self isolated:NO] || !CGRectContainsRect(CGDisplayBounds(_displayID), frame)) return nil;
    NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:ChromeBundle];
    if (apps.count != 1) return nil;
    pid_t pid = [apps.firstObject processIdentifier];
    NSNumber *identifier = nil;
    for (NSDictionary *info in chromeWindowInfos(pid)) {
        if (!CGRectEqualToRect(serverFrame(info), frame)) continue;
        NSNumber *candidate = info[(id)kCGWindowNumber];
        if (identifier || ![info[(id)kCGWindowIsOnscreen] boolValue] || windowSpaces(candidate.unsignedIntValue).count != 1)
            return nil;
        identifier = candidate;
    }
    if (!identifier) return nil;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, .1);
    id focused = attribute(app, kAXFocusedWindowAttribute);
    CFRelease(app);
    CGWindowID focusedID = focused ? windowIdentifier((__bridge AXUIElementRef)focused) : 0;
    if (!focusedID || focusedID == identifier.unsignedIntValue) return nil;
    return @{@"pid":@(pid), @"window":identifier, @"frame":frameValues(frame)};
}

- (void)finishChromePlacement:(ParkedWindow *)record restoring:(BOOL)restoring destination:(CGRect)destination
                        known:(NSSet *)known result:(NSDictionary *)result attempts:(NSUInteger)attempts {
    if (_chromePlacement != record) return;
    NSNumber *chromeWindow = result[@"chromeWindow"];
    NSDictionary *verified = result[@"verifiedWindow"];
    BOOL recovered = [result[@"recovered"] isEqual:@YES];
    BOOL degraded = [result[@"degraded"] isEqual:@YES];
    pid_t pid = record.pid;
    if (recovered) {
        NSArray *frame = verified[@"frame"];
        if (frame.count != 4) chromeWindow = nil;
        else {
            destination = CGRectMake([frame[0] doubleValue], [frame[1] doubleValue],
                [frame[2] doubleValue], [frame[3] doubleValue]);
            if (![verified isEqual:[self verifyChromeRecovery:destination]]) chromeWindow = nil;
            pid = [verified[@"pid"] intValue];
        }
    }
    NSDictionary *match = nil;
    id element = nil;
    if ([chromeWindow isKindOfClass:NSNumber.class]) {
        for (NSDictionary *info in chromeWindowInfos(pid)) {
            NSNumber *identifier = info[(id)kCGWindowNumber];
            if ((recovered ? ![identifier isEqual:verified[@"window"]] : [known containsObject:identifier]) ||
                ![info[(id)kCGWindowIsOnscreen] boolValue] || !CGRectEqualToRect(serverFrame(info), destination)) continue;
            if (match) { match = nil; break; }
            match = info;
        }
        if (match) {
            CGWindowID identifier = [match[(id)kCGWindowNumber] unsignedIntValue];
            AXUIElementRef app = AXUIElementCreateApplication(pid);
            AXUIElementSetMessagingTimeout(app, .1);
            for (id candidate in attribute(app, kAXWindowsAttribute))
                if (windowIdentifier((__bridge AXUIElementRef)candidate) == identifier) { element = candidate; break; }
            CFRelease(app);
        }
        if (!element && attempts) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 75 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                [self finishChromePlacement:record restoring:restoring destination:destination known:known result:result attempts:attempts - 1];
            });
            return;
        }
    }
    _chromePlacement = nil;
    _chromePlacementRunning = NO;
    if (!element) {
        _status = [result[@"safe"] isEqual:@YES] ? @"Chrome could not transplant this window — use the native action" :
            @"Chrome placement not confirmed — inspect Chrome before retrying";
        return;
    }
    if (restoring) [self removeParkedWindow:record];
    record.identifier = [match[(id)kCGWindowNumber] unsignedIntValue];
    record.pid = pid;
    record.element = element;
    record.chromeWindow = chromeWindow;
    record.spareTabReference = nil;
    record.title = [self titleForWindow:(__bridge AXUIElementRef)element info:match];
    _parked[@(record.identifier)] = record;
    if (restoring && !recovered) {
        _status = [self restoreWindow:record] ? nil : @"Chrome tabs moved but the original Space was not restored";
    } else {
        [self check:record];
        if (record.contained && _chromeRelay) {
            record.relayRegistration = NSUUID.UUID.UUIDString;
            record.relayAXReadAt = 0;
            [_chromeTargets addObject:record];
        }
        _status = !record.contained ? @"Chrome replacement is not contained — restore from the menu" :
            !recovered ? nil : ![result[@"repaired"] isEqual:@YES] ? @"Recovered on V; scroll repair not confirmed" :
            degraded ? @"Recovered on V; closed tabs reopened without live state" : @"Live Chrome tabs recovered on V";
    }
    if (!_status && ![result[@"repaired"] isEqual:@YES]) _status = @"Chrome tabs moved; scroll repair not confirmed";
}

- (void)restoreChromeLayout:(NSDictionary<NSArray *, NSArray *> *)saved
                        pid:(pid_t)pid attempts:(NSUInteger)attempts applied:(BOOL)applied {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSDictionary *current = [app.bundleIdentifier isEqualToString:ChromeBundle] && !app.terminated
        ? chromeLayout() : nil;
    if (current && current.count == saved.count) {
        NSMutableString *changes = [NSMutableString string];
        BOOL matched = YES;
        for (NSArray *key in saved) {
            NSArray *match = current[key];
            if (!match) { matched = NO; break; }
            if (_relaunchParked[key]) continue;
            NSArray *frame = saved[key][1];
            if (![frame isEqual:match[1]])
                [changes appendFormat:@"set bounds of window id %@ to {%@, %@, %@, %@}\n",
                    scriptString(match[0]), frame[0], frame[1], frame[2], frame[3]];
        }
        if (matched && !changes.length) {
            if (_relaunchParked.count) {
                [self rebindRelaunchedChrome:current saved:saved pid:pid attempts:120];
                return;
            }
            _chromeRelaunching = NO;
            _status = @"Chrome window layout restored";
            return;
        }
        if (matched && !applied && attempts) {
            chromeScript(changes);
            applied = YES;
            attempts = MIN(attempts, 4);
        }
    }
    if (!attempts || !app || app.terminated) {
        [_relaunchParked removeAllObjects];
        _chromeRelaunching = NO;
        _status = @"Could not verify the restored Chrome window layout";
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self restoreChromeLayout:saved pid:pid attempts:attempts-1 applied:applied];
    });
}

- (BOOL)canRelaunchParkedChrome {
    if (!_chromeRelay || _chromeRelaunching || _chromePlacement || _pending || !_parked.count ||
        ![self isolated:NO]) return NO;
    for (ParkedWindow *record in _parked.allValues)
        if (!record.contained || !record.chromeWindow || ![_chromeTargets containsObject:record]) return NO;
    return YES;
}

- (void)relaunchParkedChrome:(id)sender {
    if (![self canRelaunchParkedChrome]) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Relaunch Chrome with parked windows?";
    alert.informativeText = @"Chrome will quit normally. Live documents and ongoing input do not survive. Chrome may briefly show restored windows before Parachute verifies their placement. Reconnect the bundled extension using the same pairing after Chrome reopens.";
    [alert addButtonWithTitle:@"Relaunch"];
    [alert addButtonWithTitle:@"Cancel"];
    if ([alert runModal] != NSAlertFirstButtonReturn || ![self canRelaunchParkedChrome]) return;
    NSArray<NSRunningApplication *> *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:ChromeBundle];
    NSURL *chrome = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:ChromeBundle];
    NSDictionary *layout = apps.count == 1 && chrome ? chromeLayout() : nil;
    NSMutableDictionary *parked = [NSMutableDictionary dictionary];
    for (NSArray *key in layout) {
        NSInteger extensionID = [layout[key][0] integerValue];
        for (ParkedWindow *record in _parked.allValues) {
            if (record.chromeWindow.integerValue != extensionID ||
                !CGRectEqualToRect(serverFrame(windowInfo(record.identifier)), chromeLayoutFrame(layout[key][1]))) continue;
            parked[key] = record;
        }
    }
    if (parked.count != _parked.count) {
        _status = @"Could not match every parked Chrome window; no relaunch performed";
        return;
    }
    _relaunchParked = parked;
    _chromeRelaunching = YES;
    _status = @"Relaunching Chrome…";
    [apps.firstObject terminate];
    [self launchChromeForRelay:chrome layout:layout attempts:60];
}

- (void)rebindRelaunchedChrome:(NSDictionary *)current saved:(NSDictionary *)saved pid:(pid_t)pid
                     attempts:(NSUInteger)attempts {
    NSArray *key = _relaunchParked.allKeys.firstObject;
    if (!key) {
        _chromeRelaunching = NO;
        _status = _chromeRelay ? @"Chrome layout restored — reconnect the extension if needed" : @"Chrome Relay stopped";
        return;
    }
    ParkedWindow *record = _relaunchParked[key];
    NSDictionary *fresh = chromeLayout();
    NSArray *entry = fresh[key];
    CGRect destination = chromeLayoutFrame(saved[key][1]);
    NSNumber *chromeWindow = entry ? @([entry[0] integerValue]) : nil;
    CGRect frame = entry ? chromeLayoutFrame(entry[1]) : CGRectNull;
    NSDictionary *verified = chromeWindow ? [self verifyChromeRecovery:frame] : nil;
    __weak VirtualWindows *weakSelf = self;
    if (verified) {
        _chromePlacement = record;
        [self finishChromePlacement:record restoring:YES destination:frame known:nil
            result:@{@"chromeWindow":chromeWindow, @"recovered":@YES, @"repaired":@YES, @"verifiedWindow":verified} attempts:0];
        if (record.pid != pid) goto retry;
        [_relaunchParked removeObjectForKey:key];
        [self rebindRelaunchedChrome:current saved:saved pid:pid attempts:attempts];
        return;
    }
    if (chromeWindow && [self isolated:NO] && CGRectContainsRect(CGDisplayBounds(_displayID), destination)) {
        NSDictionary *job = @{@"source":frameValues(frame), @"destination":frameValues(destination),
            @"recovery":frameValues(destination), @"chromeWindow":chromeWindow,
            @"urls":[key subarrayWithRange:NSMakeRange(1, key.count - 1)]};
        if ([_chromeRelay transplant:job approveRecovery:^NSDictionary *{
            return [weakSelf verifyChromeRecovery:destination];
        } completion:^(NSDictionary *result) {
            VirtualWindows *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSMutableDictionary *adoption = [result mutableCopy];
            if (adoption && ![adoption[@"recovered"] isEqual:@YES] && adoption[@"chromeWindow"]) {
                adoption[@"recovered"] = @YES;
                adoption[@"verifiedWindow"] = [strongSelf verifyChromeRecovery:destination];
            }
            [strongSelf finishChromePlacement:record restoring:YES destination:destination known:nil result:adoption attempts:0];
            if (record.pid == pid) {
                [strongSelf->_relaunchParked removeObjectForKey:key];
                [strongSelf rebindRelaunchedChrome:current saved:saved pid:pid attempts:attempts];
            } else {
                [strongSelf->_relaunchParked removeAllObjects];
                strongSelf->_chromeRelaunching = NO;
                strongSelf->_status = @"Could not verify a restored Chrome window on V — inspect Chrome";
            }
        }]) {
            _chromePlacement = record;
            _chromePlacementRunning = YES;
            return;
        }
        _status = @"Restored Chrome window not on V — reconnect the extension";
    }
retry:
    if (!attempts || !_chromeRelay) {
        [_relaunchParked removeAllObjects];
        _chromeRelaunching = NO;
        _status = @"Could not verify every restored Chrome window on V — inspect Chrome";
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self rebindRelaunchedChrome:current saved:saved pid:pid attempts:attempts-1];
    });
}

- (void)launchChromeForRelay:(NSURL *)chrome layout:(NSDictionary *)layout attempts:(NSUInteger)attempts {
    if (!_chromeRelay) {
        _chromeRelaunching = NO;
        return;
    }
    if ([NSRunningApplication runningApplicationsWithBundleIdentifier:ChromeBundle].count) {
        if (!attempts) {
            [_relaunchParked removeAllObjects];
            _chromeRelaunching = NO;
            _status = @"Chrome did not quit; no relaunch performed";
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self launchChromeForRelay:chrome layout:layout attempts:attempts-1];
        });
        return;
    }
    NSWorkspaceOpenConfiguration *configuration = NSWorkspaceOpenConfiguration.configuration;
    configuration.arguments = @[@"--restore-last-session", @"--silent-debugger-extension-api"];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:chrome configuration:configuration
        completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (error || !app) {
                    [self->_relaunchParked removeAllObjects];
                    self->_chromeRelaunching = NO;
                    self->_status = @"Chrome relaunch failed";
                } else if (layout.count) {
                    [self restoreChromeLayout:layout pid:app.processIdentifier attempts:30 applied:NO];
                } else {
                    self->_chromeRelaunching = NO;
                }
            });
        }];
}

- (void)setUpChromeRelay:(id)sender {
    if (_chromeRelaunching) return;
    NSURL *extension = [NSBundle.mainBundle URLForResource:@"ChromeEngine" withExtension:nil];
    NSURL *chrome = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:ChromeBundle];
    if (!extension || !chrome) { _status = @"Chrome or the bundled extension was not found"; return; }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Enable experimental Chrome Relay?";
    alert.informativeText = @"Use a test profile with no sensitive tabs. Relaunch quits Chrome normally, restores the previous session, and disables debugger warnings for extensions in that Chrome process. Allow Automation access to Chrome to save and restore window frames. Finder reveals the bundled ChromeEngine folder. Open chrome://extensions, enable Developer mode and Load unpacked; select that folder. Then copy the pairing from Parachute, paste it in the extension options, and register a parked Chrome window from its submenu.";
    [alert addButtonWithTitle:@"Enable & Relaunch Chrome"];
    [alert addButtonWithTitle:@"Enable (Chrome Already Configured)"];
    [alert addButtonWithTitle:@"Cancel"];
    [NSApp activateIgnoringOtherApps:YES];
    NSModalResponse response = [alert runModal];
    if (response != NSAlertFirstButtonReturn && response != NSAlertSecondButtonReturn) return;
    if (response == NSAlertFirstButtonReturn && _parked.count) {
        _status = @"Restore parked windows before relaunching Chrome";
        return;
    }
    NSArray<NSRunningApplication *> *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:ChromeBundle];
    NSDictionary *layout = nil;
    if (response == NSAlertFirstButtonReturn && apps.count) {
        if (apps.count == 1) layout = chromeLayout();
        if (!layout) {
            _status = @"Could not save a unique Chrome window layout; no relaunch performed";
            return;
        }
    }
    __weak VirtualWindows *weakSelf = self;
    _chromeRelay = [[ChromeRelay alloc] initWithTargets:^NSArray *{ return [weakSelf chromeTargets] ?: @[]; }];
    if (!_chromeRelay) { _status = @"Could not start Chrome Relay"; return; }
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[extension]];
    if (response == NSAlertFirstButtonReturn) {
        _chromeRelaunching = YES;
        [apps.firstObject terminate];
        [self launchChromeForRelay:chrome layout:layout attempts:60];
    }
}

- (BOOL)supportsBrowserTabs:(ParkedWindow *)record {
    NSString *bundle = [NSRunningApplication runningApplicationWithProcessIdentifier:record.pid].bundleIdentifier;
    return [bundle isEqualToString:ChromeBundle];
}

- (NSString *)chromeTabScript:(ParkedWindow *)record URL:(NSString *)url {
    CGRect frame = serverFrame(windowInfo(record.identifier));
    if (CGRectIsEmpty(frame)) return nil;
    NSMutableString *script = [NSMutableString stringWithFormat:
        @"set matches to {}\nrepeat with candidate in windows\n"
         "if bounds of candidate is {%.0f, %.0f, %.0f, %.0f} then set end of matches to id of candidate\n"
         "end repeat\nif (count of matches) is not 1 then error \"Could not identify the parked Chrome window.\"\n"
         "tell window id (item 1 of matches)\n"
         "set keep to active tab index\nset spareID to %@\n"
         "if spareID is in (id of every tab) then\n"
         "if URL of tab id spareID is not \"chrome://newtab/\" then set spareID to \"\"\nend if\n"
         "if spareID is not in (id of every tab) then\n"
         "make new tab at end of tabs\nset spareID to id of last tab\n"
         "set active tab index to keep\nend if\n",
        CGRectGetMinX(frame), CGRectGetMinY(frame), CGRectGetMaxX(frame), CGRectGetMaxY(frame),
        scriptString(record.spareTabReference ?: @"")];
    [script appendString:@"execute tab id spareID javascript \"true\"\n"];
    if (url) {
        NSData *quotedURL = [NSJSONSerialization dataWithJSONObject:url options:NSJSONWritingFragmentsAllowed error:nil];
        if (!quotedURL) return nil;
        NSString *javascript = [NSString stringWithFormat:@"location.href=%@; void 0",
            [[NSString alloc] initWithData:quotedURL encoding:NSUTF8StringEncoding]];
        [script appendFormat:@"make new tab at end of tabs\nset openedID to id of last tab\n"
                              "set active tab index to keep\nexecute tab id openedID javascript %@\n", scriptString(javascript)];
    }
    [script appendString:@"return spareID\nend tell\n"];
    return script;
}

- (NSString *)runTabAction:(ParkedWindow *)record URL:(NSString *)url askPermission:(BOOL)ask {
    [self check:record];
    if (_parked[@(record.identifier)] != record || !record.contained || ![self supportsBrowserTabs:record])
        return @"The target is not a parked Google Chrome window.";
    NSAppleEventDescriptor *target = [NSAppleEventDescriptor descriptorWithProcessIdentifier:record.pid];
    OSStatus permission = AEDeterminePermissionToAutomateTarget(target.aeDesc, kAECoreSuite, kAECreateElement, ask);
    if (permission != noErr)
        return permission == errAEEventWouldRequireUserConsent
            ? @"Enable Tab Opening from the parked window's menu first."
            : @"Allow Parachute to control Google Chrome in System Settings → Privacy & Security → Automation.";
    NSString *body = [self chromeTabScript:record URL:url];
    if (!body) return @"Could not identify the parked Chrome window.";
    NSString *script = [NSString stringWithFormat:
        @"with timeout of 4 seconds\ntell application id \"%@\"\n%@end tell\nend timeout", ChromeBundle, body];
    NSDictionary *error;
    NSAppleEventDescriptor *result = [[[NSAppleScript alloc] initWithSource:script] executeAndReturnError:&error];
    if (!result)
        return [NSString stringWithFormat:@"Chrome could not prepare or open the tab: %@",
            error[NSAppleScriptErrorMessage] ?: @"Unknown error."];
    record.spareTabReference = result.stringValue;
    return nil;
}

- (void)enableBrowserTabs:(NSMenuItem *)sender {
    _status = [self runTabAction:sender.representedObject URL:nil askPermission:YES];
}

- (void)openBackgroundTab:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    NSAppleEventDescriptor *args = [event paramDescriptorForKeyword:keyDirectObject];
    int32_t identifier = [args descriptorAtIndex:1].int32Value;
    NSString *url = [args descriptorAtIndex:2].stringValue;
    NSURLComponents *parts = [NSURLComponents componentsWithString:url ?: @""];
    NSString *scheme = parts.scheme.lowercaseString;
    ParkedWindow *record = identifier > 0 ? _parked[@(identifier)] : nil;
    NSString *error;
    NSString *absolute = parts.URL.absoluteString;
    if (args.descriptorType != typeAEList || args.numberOfItems != 2 || !absolute.length || !parts.host.length ||
        !([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"]) ||
        [url rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
        error = @"Provide a parked window ID and an HTTP or HTTPS URL.";
    } else if (!record.spareTabReference) {
        error = @"Enable Tab Opening from the parked window's menu first.";
    } else {
        error = [self runTabAction:record URL:absolute askPermission:NO];
    }
    if (error) {
        [reply setParamDescriptor:[NSAppleEventDescriptor descriptorWithInt32:errAEEventFailed] forKeyword:keyErrorNumber];
        [reply setParamDescriptor:[NSAppleEventDescriptor descriptorWithString:error] forKeyword:keyErrorString];
    } else {
        [reply setParamDescriptor:[NSAppleEventDescriptor descriptorWithBoolean:YES] forKeyword:keyDirectObject];
    }
}

- (void)requestAccessibility:(id)sender {
    (void)sender;
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES});
}

- (void)showPicker:(id)sender {
    (void)sender;
    if (NSApp.activationPolicy != NSApplicationActivationPolicyRegular &&
        ![NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]) return;
    NSApp.delegate = self;
    if (!_picker) {
        _picker = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 460, 124)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        _picker.title = @"Park a Window";
        _picker.releasedWhenClosed = NO;
        NSTextField *instruction = [NSTextField labelWithString:@"Click this window, select a window to park, then click Park."];
        instruction.frame = NSMakeRect(20, 82, 420, 22);
        [_picker.contentView addSubview:instruction];
        _choices = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(18, 45, 424, 28) pullsDown:NO];
        _choices.accessibilityLabel = @"Window to park";
        [_picker.contentView addSubview:_choices];
        NSButton *park = [NSButton buttonWithTitle:@"Park" target:self action:@selector(parkSelection:)];
        park.frame = NSMakeRect(346, 12, 96, 30);
        [_picker.contentView addSubview:park];
        [_picker center];
    }
    [_choices removeAllItems];
    for (ParkedWindow *choice in [self candidates]) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:choice.title action:NULL keyEquivalent:@""];
        item.representedObject = choice;
        [_choices.menu addItem:item];
    }
    if (!_choices.numberOfItems) [_choices addItemWithTitle:@"No movable windows"];
    [_choices selectItemAtIndex:0];
    [_picker orderFrontRegardless];
}

- (BOOL)pickerHasForeground {
    return _picker.isKeyWindow && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == getpid();
}

- (void)parkSelection:(id)sender {
    (void)sender;
    if ([self parkWindow:_choices.selectedItem.representedObject afterDisplaySetup:NO])
        [_choices removeItemAtIndex:_choices.indexOfSelectedItem];
}

- (void)parkInactive:(NSMenuItem *)sender {
    ParkedWindow *record = sender.representedObject;
    record.inactiveParkFocus = inactiveParkFocus(record.pid);
    if (!record.inactiveParkFocus) {
        _status = @"Cannot verify inactive placement; use Park a Window";
        return;
    }
    [self parkWindow:record afterDisplaySetup:NO];
}

- (void)createWindow:(NSMenuItem *)sender {
    if (_creation || _pending) return;
    WindowCreation *request = [WindowCreation new];
    request.app = sender.representedObject;
    request.previousApp = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (!request.previousApp || request.previousApp.processIdentifier == getpid()) {
        _status = @"Could not identify the previously active app";
        return;
    }
    AXUIElementRef previous = AXUIElementCreateApplication(request.previousApp.processIdentifier);
    AXUIElementSetMessagingTimeout(previous, .15);
    request.previousWindow = attribute(previous, kAXFocusedWindowAttribute);
    CFRelease(previous);
    AXUIElementRef app = AXUIElementCreateApplication(request.app.processIdentifier);
    AXUIElementSetMessagingTimeout(app, .15);
    request.element = CFBridgingRelease(app);
    if (!newWindowMenuItem(app)) {
        _status = @"This app does not expose a supported New Window command";
        return;
    }
    _creation = request;
    _status = @"Preparing virtual display…";
    if (!_display && _observingDisplays) _display = _factory(&_displayID);
    [self beginCreation:request attempts:60];
}

- (void)beginCreation:(WindowCreation *)request attempts:(NSUInteger)attempts {
    if (_creation != request) return;
    if (_display && ![self isolated:NO] && attempts) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self beginCreation:request attempts:attempts - 1];
        });
        return;
    }
    if (!_display || ![self isolated:NO]) {
        if (!_parked.count) {
            _display = nil;
            _displayID = 0;
        }
        _creation = nil;
        _status = @"Could not create an independent virtual display";
        return;
    }
    if (![NSWorkspace.sharedWorkspace.frontmostApplication isEqual:request.previousApp]) {
        _creation = nil;
        _status = @"Active app changed before creating the window";
        return;
    }
    AXUIElementRef app = (__bridge AXUIElementRef)request.element;
    id items = attribute(app, kAXWindowsAttribute);
    id command = newWindowMenuItem(app);
    if (![items isKindOfClass:NSArray.class] || !command) {
        _creation = nil;
        _status = @"Could not identify the app’s windows or New Window command";
        return;
    }
    NSMutableSet *existing = [NSMutableSet set];
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionAll | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    if (!windows) {
        _creation = nil;
        _status = @"Could not identify the app’s existing windows";
        return;
    }
    for (NSDictionary *info in windows) {
        NSNumber *identifier = info[(id)kCGWindowNumber];
        if (identifier && [info[(id)kCGWindowOwnerPID] intValue] == request.app.processIdentifier)
            [existing addObject:identifier];
    }
    for (id item in items) {
        CGWindowID identifier = windowIdentifier((__bridge AXUIElementRef)item);
        if (identifier) [existing addObject:@(identifier)];
    }
    request.existing = existing;
    AXError status = AXUIElementPerformAction((__bridge AXUIElementRef)command, kAXPressAction);
    if (status == kAXErrorSuccess || status == kAXErrorCannotComplete)
        [self findCreatedWindow:request attempts:30];
    else {
        _status = @"The app did not accept its New Window command";
        [self restoreFocus:request attempts:5];
    }
}

- (void)findCreatedWindow:(WindowCreation *)request attempts:(NSUInteger)attempts {
    if (_creation != request) return;
    pid_t pid = request.app.processIdentifier;
    ParkedWindow *record = nil;
    for (id item in attribute((__bridge AXUIElementRef)request.element, kAXWindowsAttribute)) {
        AXUIElementRef window = (__bridge AXUIElementRef)item;
        CGWindowID identifier = windowIdentifier(window);
        if (!identifier || [request.existing containsObject:@(identifier)] || _parked[@(identifier)] ||
            ![attribute(window, kAXSubroleAttribute) isEqual:(__bridge NSString *)kAXStandardWindowSubrole] ||
            [attribute(window, kAXModalAttribute) boolValue]) continue;
        NSDictionary *info = windowInfo(identifier);
        if ([info[(id)kCGWindowOwnerPID] intValue] != pid || [info[(id)kCGWindowLayer] intValue]) continue;
        if (record) {
            _status = @"More than one new window appeared; none was parked";
            [self restoreFocus:request attempts:5];
            return;
        }
        record = [ParkedWindow new];
        record.identifier = identifier;
        record.pid = pid;
        record.element = item;
        record.requested = YES;
        record.title = [self titleForWindow:window info:info];
    }
    CGRect actual;
    CGRect frame = record ? serverFrame(windowInfo(record.identifier)) : CGRectNull;
    if (record && !CGRectIsEmpty(frame) && windowFrame((__bridge AXUIElementRef)record.element, actual) &&
        CGRectEqualToRect(frame, actual)) {
        [self parkWindow:record afterDisplaySetup:NO];
        [self restoreFocus:request attempts:5];
    } else if (attempts) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self findCreatedWindow:request attempts:attempts - 1];
        });
    } else {
        _status = @"Could not identify a newly created window";
        [self restoreFocus:request attempts:5];
    }
}

- (void)restoreFocus:(WindowCreation *)request attempts:(NSUInteger)attempts {
    if (_creation != request) return;
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (![front isEqual:request.previousApp] && ![front isEqual:request.app] && front.processIdentifier != getpid()) {
        _creation = nil;
        return;
    }
    AXUIElementRef previous = AXUIElementCreateApplication(request.previousApp.processIdentifier);
    AXUIElementSetMessagingTimeout(previous, .15);
    id focused = attribute(previous, kAXFocusedWindowAttribute);
    CFRelease(previous);
    BOOL active = [front isEqual:request.previousApp];
    if (active && (!request.previousWindow || [focused isEqual:request.previousWindow])) {
        _creation = nil;
        return;
    }
    if (!attempts) {
        _creation = nil;
        _status = _status ? [_status stringByAppendingString:@"; previous focus not restored"] :
            @"Could not restore the previously focused window";
        return;
    }
    if (!active) [request.previousApp activateWithOptions:0];
    if (request.previousWindow && ![focused isEqual:request.previousWindow]) {
        AXUIElementRef window = (__bridge AXUIElementRef)request.previousWindow;
        AXUIElementSetAttributeValue(window, kAXMainAttribute, kCFBooleanTrue);
        AXUIElementPerformAction(window, kAXRaiseAction);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self restoreFocus:request attempts:attempts - 1];
    });
}

- (BOOL)parkWindow:(ParkedWindow *)record afterDisplaySetup:(BOOL)afterDisplaySetup {
    _status = nil;
    if (!record || _pending || _chromePlacement || _parked[@(record.identifier)]) return NO;
    BOOL direct = record.inactiveParkFocus != nil;
    BOOL fromPicker = !record.automatic && !record.requested && !direct;
    if (fromPicker && ![self pickerHasForeground]) {
        _status = @"Click the Park a Window window and try again";
        return NO;
    }
    AXUIElementRef window = (__bridge AXUIElementRef)record.element;
    CGRect currentFrame;
    NSDictionary *info = windowInfo(record.identifier);
    if (!info || [info[(id)kCGWindowOwnerPID] intValue] != record.pid ||
        (direct && (windowIdentifier(window) != record.identifier || ![info[(id)kCGWindowIsOnscreen] boolValue])) ||
        !windowFrame(window, currentFrame) ||
        !CGRectEqualToRect(currentFrame, serverFrame(info))) {
        _status = @"Window is no longer available";
        return NO;
    }
    NSArray<NSNumber *> *spaces = windowSpaces(record.identifier);
    if (spaces.count != 1) {
        _status = @"Cannot identify a single original Space";
        return NO;
    }
    if (!afterDisplaySetup) {
        record.original = currentFrame;
        record.spaces = spaces;
    } else if (direct && (!CGRectEqualToRect(currentFrame, record.original) || ![spaces isEqualToArray:record.spaces])) {
        _status = @"Window moved before inactive placement; use Park a Window";
        return NO;
    }
    if (!_display && _observingDisplays) {
        _pending = record;
        _display = _factory(&_displayID);
        if (_display) {
            _status = @"Preparing virtual display…";
            [self isolated:YES];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (self->_pending != record) return;
                NSLog(@"Workspace reconfiguration timed out");
                [self isolated:YES];
                self->_pending = nil;
                self->_display = nil;
                self->_displayID = 0;
                self->_status = @"Could not create an independent virtual display";
            });
            return YES;
        }
        _pending = nil;
    }
    if (!_display || ![self isolated:YES]) {
        _status = @"Could not create an independent virtual display";
        return NO;
    }
    CGRect area = CGDisplayBounds(_displayID);
    if (!record.automatic && !record.requested &&
        (currentFrame.size.width > area.size.width - 24 || currentFrame.size.height > area.size.height - 56)) {
        _status = @"Window does not fit on the virtual display";
        return NO;
    }
    CGPoint destination = CGPointMake(CGRectGetMinX(area) + 12, CGRectGetMinY(area) + 44);
    CGSize stride = CGSizeMake(32, 24);
    for (;;) {
        BOOL occupied = NO;
        for (ParkedWindow *other in _parked.allValues) {
            CGRect frame = serverFrame(windowInfo(other.identifier));
            if (!CGRectIsNull(frame) && CGPointEqualToPoint(destination, frame.origin)) occupied = YES;
        }
        if (!occupied) break;
        destination.x += stride.width;
        destination.y += stride.height;
    }
    CGRect available = CGRectInset(area, 12, 12);
    CGSize size = currentFrame.size;
    if ((record.automatic || record.requested) && CGRectContainsPoint(available, destination)) {
        size.width = MIN(size.width, CGRectGetMaxX(available) - destination.x);
        size.height = MIN(size.height, CGRectGetMaxY(available) - destination.y);
    }
    if (!CGRectContainsRect(available, (CGRect){destination, size})) {
        _status = @"No room to keep another window visible on the virtual display";
        return NO;
    }
    if (fromPicker && ![self pickerHasForeground]) {
        _status = @"Click the Park a Window window and try again";
        return NO;
    }
    NSNumber *destinationSpace = direct ? currentDisplaySpace(_displayID) : nil;
    if (direct && (!destinationSpace || [spaces containsObject:destinationSpace] ||
        ![record.inactiveParkFocus isEqualToArray:inactiveParkFocus(record.pid)])) {
        _status = @"Cannot verify inactive placement; use Park a Window";
        return NO;
    }
    if (record.automatic) {
        NSNumber *alpha = info[(id)kCGWindowAlpha];
        if (!alpha || !setWindowAlpha(record.identifier, 0)) {
            _status = @"Could not hide new window before parking";
            return NO;
        }
        record.hiddenAlpha = alpha;
    }
    _parked[@(record.identifier)] = record;
    AXError moved = CGSizeEqualToSize(size, currentFrame.size) ? kAXErrorSuccess : resizeWindow(window, size);
    if (moved == kAXErrorSuccess) moved = moveWindow(window, destination);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (self->_parked[@(record.identifier)] != record) return;
        [self check:record];
        BOOL verified = !direct || ([windowSpaces(record.identifier) isEqualToArray:@[destinationSpace]] &&
            [record.inactiveParkFocus isEqualToArray:inactiveParkFocus(record.pid)]);
        if (moved != kAXErrorSuccess || !record.contained || !verified || ![self revealWindow:record]) {
            BOOL restored = [self restoreWindow:record];
            self->_status = direct ? (restored ? @"Inactive placement failed; use Park a Window" :
                @"Inactive placement failed; use Restore Window") : @"Could not park window on virtual display";
            if (direct && !restored) record.contained = NO;
        } else {
            [self watchWindowsOfPID:record.pid];
        }
    });
    return YES;
}

- (BOOL)revealWindow:(ParkedWindow *)record {
    if (!record.hiddenAlpha) return YES;
    if (!setWindowAlpha(record.identifier, record.hiddenAlpha.floatValue)) return NO;
    record.hiddenAlpha = nil;
    return YES;
}

- (void)check:(ParkedWindow *)record {
    NSDictionary *info = windowInfo(record.identifier);
    record.contained = info && [info[(id)kCGWindowOwnerPID] intValue] == record.pid &&
        [self isolated:NO] && CGRectContainsRect(CGDisplayBounds(_displayID), serverFrame(info));
}

- (BOOL)restoreWindow:(ParkedWindow *)record {
    NSNumber *key = @(record.identifier);
    if (_parked[key] != record) return YES;
    [self removeChromeTarget:record];
    NSDictionary *info = windowInfo(record.identifier);
    AXUIElementRef window = (__bridge AXUIElementRef)record.element;
    CGRect actual;
    if (info && [info[(id)kCGWindowOwnerPID] intValue] == record.pid) {
        if (!windowFrame(window, actual)) {
            [self revealWindow:record];
            return NO;
        }
        if (!CGPointEqualToPoint(actual.origin, record.original.origin) &&
            moveWindow(window, record.original.origin) != kAXErrorSuccess) {
            [self revealWindow:record];
            return NO;
        }
        if ((record.automatic || record.requested) && !CGSizeEqualToSize(actual.size, record.original.size) &&
            resizeWindow(window, record.original.size) != kAXErrorSuccess) {
            [self revealWindow:record];
            return NO;
        }
        for (int i = 0; i < 8 && !CGPointEqualToPoint(serverFrame(windowInfo(record.identifier)).origin, record.original.origin); ++i)
            [NSThread sleepForTimeInterval:.025];
        NSArray *spaces = windowSpaces(record.identifier);
        if (![spaces isEqualToArray:record.spaces]) {
            moveToSpace(record.identifier, record.spaces.firstObject);
            for (int i = 0; i < 8 && ![windowSpaces(record.identifier) isEqualToArray:record.spaces]; ++i)
                [NSThread sleepForTimeInterval:.025];
        }
        CGRect restored = serverFrame(windowInfo(record.identifier));
        if (![self revealWindow:record] || !CGPointEqualToPoint(restored.origin, record.original.origin) ||
            ((record.automatic || record.requested) && !CGSizeEqualToSize(restored.size, record.original.size)) ||
            ![windowSpaces(record.identifier) isEqualToArray:record.spaces]) return NO;
    } else if (windowFrame(window, actual)) {
        return NO;
    }
    [self removeParkedWindow:record];
    return YES;
}

- (void)restore:(NSMenuItem *)sender {
    _status = [self restoreWindow:sender.representedObject] ? nil : @"Could not restore original position and Space";
}

- (BOOL)restoreAll {
    if (_chromePlacement) return NO;
    BOOL ok = YES;
    for (ParkedWindow *record in _parked.allValues) if (![self restoreWindow:record]) ok = NO;
    return ok;
}

- (void)quit:(id)sender {
    if ([self restoreAll]) {
        [self stopChromeRelay:nil];
        [NSApp stop:sender];
    }
    else _status = @"Restore parked windows before quitting";
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    [self quit:sender];
    return NSTerminateCancel;
}

- (void)togglePreview:(NSMenuItem *)sender {
    [self showPreview:sender.representedObject];
}

- (void)showPreview:(ParkedWindow *)record {
    if (record.panel.visible) { [record.panel orderOut:nil]; return; }
    if (@available(macOS 14.0, *)) {
        if (!CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess()) {
            _status = @"Allow Screen Recording to view previews";
            return;
        }
    } else {
        _status = @"Virtual-window previews require macOS 14 or later";
        return;
    }
    if (!record.panel) {
        NSRect area = NSScreen.screens.firstObject.visibleFrame;
        NSRect frame = NSMakeRect(NSMaxX(area) - 440, NSMaxY(area) - 330, 420, 300);
        record.panel = [[NSPanel alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable |
                      NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        record.panel.title = record.title;
        record.panel.level = NSFloatingWindowLevel;
        record.panel.hidesOnDeactivate = NO;
        record.panel.releasedWhenClosed = NO;
        record.panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
        NSView *content = record.panel.contentView;
        record.imageView = [[NSImageView alloc] initWithFrame:content.bounds];
        record.imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
        record.imageView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [content addSubview:record.imageView];
        record.caption = [NSTextField labelWithString:@"Waiting for window…"];
        record.caption.frame = NSMakeRect(12, 10, 370, 18);
        [content addSubview:record.caption];
    }
    [record.panel orderFrontRegardless];
    [self capture:record];
}

- (void)capture:(ParkedWindow *)record {
    if (@available(macOS 14.0, *)) {
        if (record.capturing || !record.panel.visible || !record.contained) return;
        record.capturing = YES;
        [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:NO
            completionHandler:^(SCShareableContent *content, NSError *) {
            SCWindow *target = nil;
            for (SCWindow *window in content.windows)
                if (window.windowID == record.identifier && window.owningApplication.processID == record.pid) {
                    target = window;
                    break;
                }
            if (!target) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    record.capturing = NO;
                    record.imageView.image = nil;
                    record.caption.stringValue = @"Window not available to ScreenCaptureKit";
                });
                return;
            }
            SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:target];
            SCStreamConfiguration *config = [SCStreamConfiguration new];
            config.showsCursor = NO;
            config.ignoreShadowsSingleWindow = YES;
            config.width = MAX(1, (NSInteger)target.frame.size.width);
            config.height = MAX(1, (NSInteger)target.frame.size.height);
            [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef image, NSError *) {
                NSImage *preview = image ? [[NSImage alloc] initWithCGImage:image size:NSZeroSize] : nil;
                dispatch_async(dispatch_get_main_queue(), ^{
                    record.capturing = NO;
                    if (!record.panel.visible || !record.contained) return;
                    record.imageView.image = preview;
                    record.caption.stringValue = preview ? @"" : @"Preview unavailable";
                });
            }];
        }];
    }
}

- (void)refresh {
    for (ParkedWindow *record in _parked.allValues) {
        if (_chromePlacement == record || [_relaunchParked.allValues containsObject:record]) continue;
        CGRect actual;
        BOOL haveAXFrame = windowFrame((__bridge AXUIElementRef)record.element, actual);
        if (!haveAXFrame && !windowInfo(record.identifier)) {
            [self removeParkedWindow:record];
            continue;
        }
        if ([_chromeTargets containsObject:record]) {
            if (haveAXFrame) record.relayAXFrame = actual;
            record.relayAXReadAt = haveAXFrame ? NSProcessInfo.processInfo.systemUptime : 0;
        }
        [self check:record];
        if (record.automatic || record.requested)
            record.title = [self titleForWindow:(__bridge AXUIElementRef)record.element info:windowInfo(record.identifier)];
        if (record.contained) [self capture:record];
        else {
            record.imageView.image = nil;
            record.caption.stringValue = @"Placement changed. Restore this window from the menu.";
        }
    }
}
@end
