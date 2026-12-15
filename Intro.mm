#import "Intro.h"
#import <AVFoundation/AVFoundation.h>
#include "Glyphs.h"

static NSString *const IntroShownKey = @"IntroShown";

static NSImageView *glyphView(glyph::Kind kind, double side) {
    NSImageView *view = [NSImageView imageViewWithImage:glyph::templateImage(kind, side, nil)];
    view.contentTintColor = NSColor.secondaryLabelColor;
    [view.widthAnchor constraintEqualToConstant:side].active = YES;
    return view;
}

static NSTextField *label(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *field = [NSTextField labelWithString:text];
    field.font = [NSFont systemFontOfSize:size weight:weight];
    field.textColor = color;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    field.maximumNumberOfLines = 1;
    return field;
}

static NSView *spacer() {
    NSView *view = [NSView new];
    [view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    return view;
}

// Esc closes the panel like the close button.
@interface IntroPanel : NSPanel
@end
@implementation IntroPanel
- (void)cancelOperation:(id)sender { [self performClose:sender]; }
@end

@implementation Intro {
    NSPanel *panel;
    NSMutableArray<NSTextField *> *lines;
    NSButton *allow;
    NSImageView *check;
    NSTextField *access;
}

+ (BOOL)firstLaunch { return ![NSUserDefaults.standardUserDefaults boolForKey:IntroShownKey]; }

- (NSStackView *)row:(glyph::Kind)kind title:(NSString *)title detail:(NSString *)detail {
    NSTextField *heading = label(title, 13, NSFontWeightSemibold, NSColor.labelColor);
    NSTextField *body = label(detail, 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    [lines addObjectsFromArray:@[heading, body]];
    NSStackView *text = [NSStackView stackViewWithViews:@[heading, body]];
    text.orientation = NSUserInterfaceLayoutOrientationVertical;
    text.alignment = NSLayoutAttributeLeading;
    text.spacing = 2;
    NSStackView *row = [NSStackView stackViewWithViews:@[glyphView(kind, 18), text]];
    row.alignment = NSLayoutAttributeCenterY;
    row.distribution = NSStackViewDistributionFill;
    row.spacing = 14;
    return row;
}

- (void)build {
    lines = [NSMutableArray array];
    panel = [[IntroPanel alloc] initWithContentRect:NSMakeRect(0,0,440,10)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable
        backing:NSBackingStoreBuffered defer:YES];
    panel.title = @"Parachute";
    panel.releasedWhenClosed = NO;
    panel.hidesOnDeactivate = NO;
    [panel standardWindowButton:NSWindowMiniaturizeButton].hidden = YES;
    [panel standardWindowButton:NSWindowZoomButton].hidden = YES;

    NSStackView *cursor = [self row:glyph::CursorBack title:@"The cursor stays off the camera displays"
        detail:@"It is moved back if it enters one. Press ⌃⌥⌘R if you lose it."];
    NSStackView *preview = [self row:glyph::HiddenPreview title:@"Hiding a preview keeps the camera on"
        detail:@"A shared screen can still show it. Stop the camera to end video."];
    NSBox *line = [NSBox new];
    line.boxType = NSBoxSeparator;
    NSStackView *camera = [self row:glyph::Lens title:@"Camera access"
        detail:@"Needed to show camera video."];
    allow = [NSButton buttonWithTitle:@"Allow Access" target:self action:@selector(allow:)];
    check = glyphView(glyph::Check, 14);
    access = label(@"", 13, NSFontWeightRegular, NSColor.secondaryLabelColor);
    for (NSView *view in @[spacer(), check, access, allow]) [camera addArrangedSubview:view];
    [camera setCustomSpacing:4 afterView:check];

    NSButton *done = [NSButton buttonWithTitle:@"Done" target:panel action:@selector(performClose:)];
    done.keyEquivalent = @"\r";
    NSStackView *footer = [NSStackView stackViewWithViews:@[spacer(), done]];
    footer.distribution = NSStackViewDistributionFill;

    NSStackView *stack = [NSStackView stackViewWithViews:@[cursor, preview, line, camera, footer]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 16;
    stack.edgeInsets = NSEdgeInsetsMake(20, 24, 20, 24);
    for (NSView *view in stack.arrangedSubviews)
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-48].active = YES;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [stack.widthAnchor constraintEqualToConstant:440].active = YES;
    panel.contentView = stack;
    [panel layoutIfNeeded];
    [panel setContentSize:stack.fittingSize];

    // Picks up a change made in System Settings.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh)
        name:NSWindowDidBecomeKeyNotification object:panel];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh)
        name:NSApplicationDidBecomeActiveNotification object:nil];
    [self refresh];
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)refresh { [self showAccess:[AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo]]; }

- (void)showAccess:(AVAuthorizationStatus)status {
    allow.hidden = status != AVAuthorizationStatusNotDetermined && status != AVAuthorizationStatusDenied;
    allow.title = status == AVAuthorizationStatusDenied ? @"Open Settings" : @"Allow Access";
    check.hidden = status != AVAuthorizationStatusAuthorized;
    access.stringValue = status == AVAuthorizationStatusAuthorized ? @"Granted"
        : status == AVAuthorizationStatusRestricted ? @"Restricted by your organization" : @"";
    access.hidden = access.stringValue.length == 0;
}

- (void)allow:(id)sender {
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo] == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
        }];
        return;
    }
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
        @"x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"]];
}

- (void)show:(id)sender {
    if (!panel) [self build];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:IntroShownKey];
    [self refresh];
    if (!panel.visible) [panel center];
    [NSApp activate];
    [panel makeKeyAndOrderFront:nil];
}

// Opening the app again from Finder is the way back in when the menu bar icon is hidden.
- (void)showOnReopen {
    [NSAppleEventManager.sharedAppleEventManager setEventHandler:self
        andSelector:@selector(reopen:withReplyEvent:) forEventClass:kCoreEventClass andEventID:kAEReopenApplication];
}

- (void)reopen:(NSAppleEventDescriptor *)event withReplyEvent:(NSAppleEventDescriptor *)reply { [self show:nil]; }

// Builds the panel without showing it or changing focus.
- (BOOL)testLayout {
    if (!panel) [self build];
    [panel layoutIfNeeded];
    for (NSTextField *field in lines) {
        if (field.frame.size.width + 0.5 < field.intrinsicContentSize.width) {
            NSLog(@"Intro line is truncated: %@", field.stringValue);
            return NO;
        }
    }
    struct { AVAuthorizationStatus status; BOOL button, check; NSString *text; } cases[] = {
        {AVAuthorizationStatusNotDetermined, YES, NO, @""},
        {AVAuthorizationStatusDenied, YES, NO, @""},
        {AVAuthorizationStatusRestricted, NO, NO, @"Restricted by your organization"},
        {AVAuthorizationStatusAuthorized, NO, YES, @"Granted"},
    };
    BOOL ok = !panel.visible;
    for (auto c : cases) {
        [self showAccess:c.status];
        ok = ok && allow.hidden != c.button && check.hidden != c.check && [access.stringValue isEqual:c.text];
    }
    [self refresh];
    return ok;
}
@end
