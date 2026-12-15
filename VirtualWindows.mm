#import "VirtualWindows.h"
#import <ApplicationServices/ApplicationServices.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <dlfcn.h>

static NSString *const DisplayReconfigured = @"ParachuteDisplayReconfigured";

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

static CGRect serverFrame(NSDictionary *info) {
    CGRect frame;
    NSDictionary *bounds = info[(id)kCGWindowBounds];
    return bounds && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &frame)
        ? frame : CGRectNull;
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
@end
@implementation ParkedWindow
@end

@implementation VirtualWindows {
    NSObject *(^_factory)(CGDirectDisplayID *);
    NSArray<NSNumber *> *_cameraDisplays;
    NSObject *_display;
    CGDirectDisplayID _displayID;
    NSMutableDictionary<NSNumber *, ParkedWindow *> *_parked;
    NSTimer *_timer;
    NSString *_status;
    ParkedWindow *_pending;
    BOOL _observingDisplays;
}

- (instancetype)initWithDisplayFactory:(NSObject *(^)(CGDirectDisplayID *))factory
                          cameraDisplays:(NSArray<NSNumber *> *)cameraDisplays {
    if (!(self = [super init])) return nil;
    _factory = [factory copy];
    _cameraDisplays = [cameraDisplays copy];
    _parked = [NSMutableDictionary dictionary];
    _menu = [NSMenu new];
    _menu.delegate = self;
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
    [_timer invalidate];
    if (_observingDisplays) CGDisplayRemoveReconfigurationCallback(displayReconfigured, nullptr);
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
    [self parkWindow:record];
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
        NSString *title = attribute((__bridge AXUIElementRef)matched, kAXTitleAttribute);
        candidate.title = [NSString stringWithFormat:@"%@ — %@", info[(id)kCGWindowOwnerName] ?: @"App",
                           title.length ? title : @"Untitled window"];
        [choices addObject:candidate];
    }
    return choices;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    if (!AXIsProcessTrusted()) [self add:@"Allow Accessibility Access…" action:@selector(requestAccessibility:) to:menu object:nil];
    else {
        NSMenu *picker = [NSMenu new];
        for (ParkedWindow *choice in [self candidates]) [self add:choice.title action:@selector(park:) to:picker object:choice];
        if (!picker.numberOfItems) [self add:@"No movable windows" action:NULL to:picker object:nil];
        [self add:@"Park a Window" action:NULL to:menu object:nil].submenu = picker;
    }
    if (_status.length) [self add:_status action:NULL to:menu object:nil];
    for (ParkedWindow *record in _parked.allValues) {
        NSMenu *controls = [NSMenu new];
        [self add:record.panel.visible ? @"Hide Preview" : @"Show Preview" action:@selector(togglePreview:) to:controls object:record];
        [self add:@"Restore Window" action:@selector(restore:) to:controls object:record];
        NSString *title = record.contained ? record.title : [record.title stringByAppendingString:@" — placement changed"];
        [self add:title action:NULL to:menu object:nil].submenu = controls;
    }
}

- (void)requestAccessibility:(id)sender {
    (void)sender;
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES});
}

- (void)park:(NSMenuItem *)sender {
    [self parkWindow:sender.representedObject];
}

- (BOOL)parkWindow:(ParkedWindow *)record {
    _status = nil;
    if (!record || _pending || _parked[@(record.identifier)]) return NO;
    AXUIElementRef window = (__bridge AXUIElementRef)record.element;
    CGRect original;
    NSDictionary *info = windowInfo(record.identifier);
    if (!info || [info[(id)kCGWindowOwnerPID] intValue] != record.pid || !windowFrame(window, original) ||
        !CGRectEqualToRect(original, serverFrame(info))) {
        _status = @"Window is no longer available";
        return NO;
    }
    record.original = original;
    record.spaces = windowSpaces(record.identifier);
    if (record.spaces.count != 1) {
        _status = @"Cannot identify a single original Space";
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
    if (original.size.width > area.size.width - 24 || original.size.height > area.size.height - 56) {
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
    if (!CGRectContainsRect(CGRectInset(area, 12, 12), (CGRect){destination, original.size})) {
        _status = @"No room to keep another window visible on the virtual display";
        return NO;
    }
    _parked[@(record.identifier)] = record;
    AXError moved = moveWindow(window, destination);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (self->_parked[@(record.identifier)] != record) return;
        [self check:record];
        if (moved != kAXErrorSuccess || !record.contained) {
            [self restoreWindow:record];
            self->_status = @"Could not park window on virtual display";
        }
    });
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
    NSDictionary *info = windowInfo(record.identifier);
    AXUIElementRef window = (__bridge AXUIElementRef)record.element;
    CGRect actual;
    if (info && [info[(id)kCGWindowOwnerPID] intValue] == record.pid) {
        if (!windowFrame(window, actual) ||
            (!CGPointEqualToPoint(actual.origin, record.original.origin) &&
             moveWindow(window, record.original.origin) != kAXErrorSuccess)) return NO;
        for (int i = 0; i < 8 && !CGPointEqualToPoint(serverFrame(windowInfo(record.identifier)).origin, record.original.origin); ++i)
            [NSThread sleepForTimeInterval:.025];
        NSArray *spaces = windowSpaces(record.identifier);
        if (![spaces isEqualToArray:record.spaces]) {
            moveToSpace(record.identifier, record.spaces.firstObject);
            for (int i = 0; i < 8 && ![windowSpaces(record.identifier) isEqualToArray:record.spaces]; ++i)
                [NSThread sleepForTimeInterval:.025];
        }
        if (!CGPointEqualToPoint(serverFrame(windowInfo(record.identifier)).origin, record.original.origin) ||
            ![windowSpaces(record.identifier) isEqualToArray:record.spaces]) return NO;
    } else if (windowFrame(window, actual)) {
        return NO;
    }
    [record.panel orderOut:nil];
    [_parked removeObjectForKey:key];
    return YES;
}

- (void)restore:(NSMenuItem *)sender {
    _status = [self restoreWindow:sender.representedObject] ? nil : @"Could not restore original position and Space";
}

- (BOOL)restoreAll {
    BOOL ok = YES;
    for (ParkedWindow *record in _parked.allValues) if (![self restoreWindow:record]) ok = NO;
    return ok;
}

- (void)quit:(id)sender {
    if ([self restoreAll]) [NSApp stop:sender];
    else _status = @"Restore parked windows before quitting";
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
        CGRect actual;
        if (!windowFrame((__bridge AXUIElementRef)record.element, actual) && !windowInfo(record.identifier)) {
            [record.panel orderOut:nil];
            [_parked removeObjectForKey:@(record.identifier)];
            continue;
        }
        [self check:record];
        if (record.contained) [self capture:record];
        else {
            record.imageView.image = nil;
            record.caption.stringValue = @"Placement changed. Restore this window from the menu.";
        }
    }
}
@end
