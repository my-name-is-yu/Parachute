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
@property BOOL checkFilter;
@property BOOL checkIME;
@end
@implementation TextSurface
- (void)keyDown:(NSEvent *)event {
    if (self.checkIME) Emit(@"appkit-key", @{@"code":@(event.keyCode),
        @"source":self.inputContext.selectedKeyboardInputSource ?: @"",
        @"keyboardType":@(event.CGEvent ? CGEventGetIntegerValueField(event.CGEvent,kCGKeyboardEventKeyboardType) : -1),
        @"keyWindow":@(self.window.isKeyWindow), @"firstResponder":@(self.window.firstResponder == self)});
    [super keyDown:event];
}
- (void)setMarkedText:(id)text selectedRange:(NSRange)selection replacementRange:(NSRange)replacement {
    [super setMarkedText:text selectedRange:selection replacementRange:replacement];
    NSRange marked = self.markedRange;
    if (self.checkIME) Emit(@"appkit-marked", @{@"value":self.string, @"hasMarked":@(self.hasMarkedText),
        @"range":@[@(marked.location),@(marked.length)]});
}
- (void)insertText:(id)text replacementRange:(NSRange)replacement {
    [super insertText:text replacementRange:replacement];
    if (self.checkIME) Emit(@"appkit-insert", @{@"value":self.string, @"hasMarked":@(self.hasMarkedText)});
}
- (void)unmarkText {
    [super unmarkText];
    if (self.checkIME) Emit(@"appkit-unmark", @{@"value":self.string, @"hasMarked":@(self.hasMarkedText)});
}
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
        fields[@"eventNumber"] = @(event.eventNumber);
        fields[@"target"] = @"text";
        fields[@"trusted"] = @NO;
    }
    Emit(kind, fields);
}
- (void)mouseDown:(NSEvent *)event {
    [self record:@"mousedown" event:event];
    if (self.checkFilter) {
        NSEvent *foreign = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:event.locationInWindow
            modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:event.windowNumber
            context:nil eventNumber:0 clickCount:1 pressure:0];
        [NSApp postEvent:foreign atStart:NO];
    }
    [super mouseDown:event];
}
- (void)mouseDragged:(NSEvent *)event { [self record:@"mousemove" event:event]; [super mouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event { [self record:@"mouseup" event:event]; [super mouseUp:event]; }
- (void)mouseMoved:(NSEvent *)event { [self record:@"mousemove" event:event]; [super mouseMoved:event]; }
- (void)mouseEntered:(NSEvent *)event { [self record:@"mouseenter" event:event]; [super mouseEntered:event]; }
- (void)cursorUpdate:(NSEvent *)event { [super cursorUpdate:event]; [self record:@"cursorupdate" event:event]; }
@end

@interface WidgetObserver : NSObject <NSTableViewDataSource>
- (void)sliderChanged:(NSSlider *)slider;
@end

@implementation WidgetObserver
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return 12; }
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [NSString stringWithFormat:@"Synthetic row %ld", (long)row];
}
- (void)sliderChanged:(NSSlider *)slider {
    Emit(@"widget-change", @{@"value":@(slider.doubleValue), @"buttons":@(NSEvent.pressedMouseButtons)});
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (argc != 3 || !(logFile = fopen(argv[1], "w"))) return 2;
        NSString *widget = @(argv[2]);
        BOOL ime = [widget isEqual:@"ime"];
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        [app finishLaunching];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(210, ime ? 100 : 460, 920, 495)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.title = @"Parachute NSTextView fixture";
        window.acceptsMouseMovedEvents = YES;
        TextSurface *text = [[TextSurface alloc] initWithFrame:window.contentView.bounds];
        text.checkFilter = [widget isEqual:@"filter"];
        text.checkIME = ime;
        text.editable = text.checkIME;
        text.selectable = YES;
        text.string = @"前置き｜青い空に白い雲が流れる｜後書き";
        text.font = [NSFont systemFontOfSize:32];
        text.textContainerInset = NSMakeSize(80, 130);
        [text addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingInVisibleRect | NSTrackingActiveInKeyWindow | NSTrackingCursorUpdate |
                NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved owner:text userInfo:nil]];
        NSView *root = text;
        NSSlider *slider = nil;
        NSSplitView *split = nil;
        NSTableView *table = nil;
        WidgetObserver *observer = [WidgetObserver new];
        if ([widget isEqual:@"slider"]) {
            root = [[NSView alloc] initWithFrame:text.frame];
            slider = [NSSlider sliderWithValue:0 minValue:0 maxValue:100 target:observer action:@selector(sliderChanged:)];
            slider.continuous = YES;
            slider.frame = NSMakeRect(150, 240, 600, 24);
            [root addSubview:slider];
        } else if ([widget isEqual:@"split"]) {
            split = [[NSSplitView alloc] initWithFrame:text.frame];
            split.vertical = YES;
            split.dividerStyle = NSSplitViewDividerStyleThick;
            for (int i = 0; i < 2; ++i)
                [split addSubview:[[NSView alloc] initWithFrame:NSMakeRect(i * 460, 0, 450, 495)]];
            root = split;
        } else if ([widget isEqual:@"table"]) {
            NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:text.frame];
            table = [[NSTableView alloc] initWithFrame:scroll.bounds];
            table.headerView = nil;
            table.rowHeight = 26;
            table.allowsMultipleSelection = YES;
            NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"synthetic"];
            column.width = 500;
            [table addTableColumn:column];
            table.dataSource = observer;
            scroll.documentView = table;
            root = scroll;
        }
        window.contentView = root;
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:table ? (NSView *)table : root];
        if (ime) text.selectedRange = NSMakeRange(text.string.length,0);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [app activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
        NSRect content = [window contentRectForFrameRect:window.frame];
        NSArray *start, *end;
        if (slider) {
            start = @[@158, @243];
            end = @[@730, @243];
        } else if (split) {
            [split adjustSubviews];
            [split setPosition:380 ofDividerAtIndex:0];
            start = @[@(NSMaxX(split.subviews[0].frame) + split.dividerThickness / 2), @220];
            end = @[@610, @220];
        } else if (table) {
            [table reloadData];
            start = @[@150, @(NSMidY([table rectOfRow:1]))];
            end = @[@150, @(NSMidY([table rectOfRow:7]))];
        } else {
            [text.layoutManager ensureLayoutForTextContainer:text.textContainer];
            NSRect first = [text firstRectForCharacterRange:NSMakeRange(4, 1) actualRange:NULL];
            NSRect last = [text firstRectForCharacterRange:NSMakeRange(14, 1) actualRange:NULL];
            start = XY(NSMakePoint(NSMinX(first) + 2 - NSMinX(content), NSMaxY(content) - NSMidY(first)));
            end = XY(NSMakePoint(NSMaxX(last) - 2 - NSMinX(content), NSMaxY(content) - NSMidY(last)));
        }
        Emit(@"ready", @{@"start":start, @"end":end, @"marker":@[@54, @64], @"recovery":@[@140, @260],
            @"ime":@[@575,start[1]], @"fileDrop":@[@560,@220], @"ownedWindow":@(window.windowNumber),
            @"viewport":XY(NSMakePoint(content.size.width, content.size.height)),
            @"outer":XY(NSMakePoint(window.frame.size.width, window.frame.size.height))});
        NSTimer *timer = [NSTimer timerWithTimeInterval:.08 repeats:YES block:^(NSTimer *unused) {
            if (slider) Emit(@"widget-sample", @{@"widget":widget, @"value":@(slider.doubleValue)});
            else if (split) Emit(@"widget-sample", @{@"widget":widget, @"divider":@(NSMaxX(split.subviews[0].frame))});
            else if (table) {
                NSMutableArray *rows = [NSMutableArray array];
                [table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { [rows addObject:@(i)]; }];
                Emit(@"widget-sample", @{@"widget":widget, @"rows":rows});
            } else [text record:@"sample" event:nil];
        }];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSEventTrackingRunLoopMode];
        [app run];
        [timer invalidate];
        fclose(logFile);
    }
    return 0;
}
