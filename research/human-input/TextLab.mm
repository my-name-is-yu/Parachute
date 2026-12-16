#import <AppKit/AppKit.h>

static FILE *logFile;
static NSInteger serial;

static NSArray *XY(NSPoint p) { return @[@(p.x), @(p.y)]; }

static void Emit(NSString *kind, NSDictionary *fields) {
    NSMutableDictionary *row = [fields mutableCopy];
    row[@"kind"] = kind;
    row[@"stage"] = @"dom";
    row[@"serial"] = @(++serial);
    row[@"receiveNs"] = @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
    NSData *line = [NSJSONSerialization dataWithJSONObject:row options:0 error:nil];
    if (line) {
        fwrite(line.bytes, 1, line.length, logFile);
        fputc('\n', logFile);
        fflush(logFile);
    }
}

@interface TextSurface : NSTextView
@end
@implementation TextSurface
- (void)record:(NSString *)kind event:(NSEvent *)event {
    NSRange range = self.selectedRange;
    NSString *selected = range.location != NSNotFound ? [self.string substringWithRange:range] : @"";
    BOOL ibeam = [NSCursor.currentCursor.image.TIFFRepresentation isEqual:NSCursor.IBeamCursor.image.TIFFRepresentation];
    NSMutableDictionary *fields = [@{@"focused":@(self.window.firstResponder == self), @"hovered":@(ibeam),
        @"ibeam":@(ibeam), @"text":selected, @"anchor":@(range.location), @"focus":@(NSMaxRange(range)),
        @"inLine":@(range.length > 0)} mutableCopy];
    if (event) {
        NSRect content = [self.window contentRectForFrameRect:self.window.frame];
        NSPoint p = [self.window convertPointToScreen:event.locationInWindow];
        fields[@"point"] = XY(NSMakePoint(p.x - NSMinX(content), NSMaxY(content) - p.y));
        fields[@"buttons"] = @(NSEvent.pressedMouseButtons);
        fields[@"target"] = @"text";
        fields[@"trusted"] = @NO;
    }
    Emit(kind, fields);
}
- (void)mouseDown:(NSEvent *)event { [self record:@"mousedown" event:event]; [super mouseDown:event]; }
- (void)mouseDragged:(NSEvent *)event { [self record:@"mousemove" event:event]; [super mouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event { [self record:@"mouseup" event:event]; [super mouseUp:event]; }
- (void)mouseMoved:(NSEvent *)event { [self record:@"mousemove" event:event]; [super mouseMoved:event]; }
- (void)mouseEntered:(NSEvent *)event { [self record:@"mouseenter" event:event]; [super mouseEntered:event]; }
- (void)cursorUpdate:(NSEvent *)event { [super cursorUpdate:event]; [self record:@"cursorupdate" event:event]; }
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (argc != 2 || !(logFile = fopen(argv[1], "w"))) return 2;
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        [app finishLaunching];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(210, 460, 920, 495)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.title = @"Parachute NSTextView fixture";
        window.acceptsMouseMovedEvents = YES;
        TextSurface *text = [[TextSurface alloc] initWithFrame:window.contentView.bounds];
        text.editable = NO;
        text.selectable = YES;
        text.string = @"前置き｜青い空に白い雲が流れる｜後書き";
        text.font = [NSFont systemFontOfSize:32];
        text.textContainerInset = NSMakeSize(80, 130);
        [text addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingInVisibleRect | NSTrackingActiveInKeyWindow | NSTrackingCursorUpdate |
                NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved owner:text userInfo:nil]];
        window.contentView = text;
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:text];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [app activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
        [text.layoutManager ensureLayoutForTextContainer:text.textContainer];
        NSRect content = [window contentRectForFrameRect:window.frame];
        NSRect first = [text firstRectForCharacterRange:NSMakeRange(4, 1) actualRange:NULL];
        NSRect last = [text firstRectForCharacterRange:NSMakeRange(14, 1) actualRange:NULL];
        NSArray *start = XY(NSMakePoint(NSMinX(first) + 2 - NSMinX(content), NSMaxY(content) - NSMidY(first)));
        NSArray *end = XY(NSMakePoint(NSMaxX(last) - 2 - NSMinX(content), NSMaxY(content) - NSMidY(last)));
        Emit(@"ready", @{@"start":start, @"end":end, @"marker":@[@54, @64], @"recovery":@[@140, @260],
            @"viewport":XY(NSMakePoint(content.size.width, content.size.height)),
            @"outer":XY(NSMakePoint(window.frame.size.width, window.frame.size.height))});
        [NSTimer scheduledTimerWithTimeInterval:.08 repeats:YES block:^(NSTimer *timer) {
            [text record:@"sample" event:nil];
        }];
        [app run];
        fclose(logFile);
    }
    return 0;
}
