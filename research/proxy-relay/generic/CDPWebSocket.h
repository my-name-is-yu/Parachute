#import <Carbon/Carbon.h>

typedef void (^CDPReply)(NSDictionary *result);

static NSString *CDPApprovalDeferral(void) {
    const CGEventType activity[] = {kCGEventKeyDown, kCGEventKeyUp, kCGEventFlagsChanged,
        kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventRightMouseDown, kCGEventOtherMouseDown,
        kCGEventLeftMouseUp, kCGEventRightMouseUp, kCGEventOtherMouseUp,
        kCGEventLeftMouseDragged, kCGEventRightMouseDragged, kCGEventOtherMouseDragged, kCGEventScrollWheel};
    for (NSUInteger i = 0; i < sizeof(activity) / sizeof(*activity); i++) {
        if (CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, activity[i]) < 5)
            return @"recent-input";
    }
    id system = CFBridgingRelease(AXUIElementCreateSystemWide());
    id focus = Read(Ref(system), @"AXFocusedUIElement");
    if (!focus) return @"unknown-focus";
    if ([Read(Ref(focus), @"AXEditable") isEqual:@YES] ||
        ![@[@"AXButton", @"AXLink", @"AXCheckBox", @"AXRadioButton", @"AXStaticText",
            @"AXImage", @"AXMenuItem"] containsObject:Read(Ref(focus), @"AXRole") ?: @""])
        return @"possible-composition";
    return nil;
}

@interface CDPWebSocketRelay : NSObject <CDPVideoRelay>
@property(nonatomic, readonly) NSImage *frame;
@property(nonatomic, copy) void (^frameChanged)(void);
- (instancetype)initWithPortFile:(NSString *)path targetURL:(NSString *)url testLink:(BOOL)testLink;
@property(nonatomic) CGDirectDisplayID tabDisplay;
@property(nonatomic) BOOL testSubmitTimeout;
@property(nonatomic) BOOL nativeVideo;
@property(nonatomic) BOOL testLaunchEndpoint;
@end

@implementation CDPWebSocketRelay {
    NSString *_portFile, *_targetURL, *_deferral, *_pageSession, *_target, *_browserContext, *_openingURL, *_pendingLink;
    NSURLSession *_session;
    NSURLSessionWebSocketTask *_socket;
    NSMutableDictionary<NSNumber *, CDPReply> *_pending;
    NSMutableDictionary<NSString *, NSString *> *_pageSessions;
    NSMutableArray<RelayIntent *> *_input;
    NSNumber *_windowID;
    NSRect _bounds;
    NSData *_lastImage, *_lastScreencast;
    uint64_t _lastCastChange;
    NSUInteger _commandID, _frameID;
    BOOL _runningInput, _mouseHeld, _attempted, _middleClick, _testLink;
    NSString *_dialogType;
    NSUInteger _dialogID;
    BOOL _handlingDialog;
}

- (instancetype)initWithPortFile:(NSString *)path targetURL:(NSString *)url testLink:(BOOL)testLink {
    NSURLComponents *target = [NSURLComponents componentsWithString:url];
    if (!target.host.length || target.user || target.password ||
        ![@[@"http", @"https"] containsObject:target.scheme ?: @""]) return nil;
    self = [super init];
    if (!self) return nil;
    _portFile = [path copy];
    _targetURL = [url copy];
    _testLink = testLink;
    _pending = [NSMutableDictionary dictionary];
    _pageSessions = [NSMutableDictionary dictionary];
    _input = [NSMutableArray array];
    return self;
}

- (void)startWithBounds:(NSRect)bounds {
    _bounds = bounds;
    [self awaitIdle];
}

- (void)awaitIdle {
    if (_attempted) return;
    NSString *reason = CDPApprovalDeferral();
    if (reason) {
        if (![reason isEqual:_deferral]) Log(@"cdp-ws-deferred", @{@"reason": reason, @"idleSeconds": @5});
        _deferral = reason;
        __weak CDPWebSocketRelay *weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [weak awaitIdle];
        });
        return;
    }
    _attempted = YES;
    NSDictionary *file = [NSFileManager.defaultManager attributesOfItemAtPath:_portFile error:NULL];
    if (![file[NSFileType] isEqual:NSFileTypeRegular] || [file[NSFileSize] unsignedIntegerValue] > 512) {
        [self stop:@"missing-port-file"];
        return;
    }
    NSString *endpoint = [NSString stringWithContentsOfFile:_portFile encoding:NSUTF8StringEncoding error:NULL];
    NSArray<NSString *> *lines = [endpoint componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    NSString *port = lines.firstObject;
    NSInteger number = port.integerValue;
    if (number < 1 || number > 65535 || ![port isEqual:[@(number) stringValue]] ||
        lines.count < 2 || ![lines[1] hasPrefix:@"/devtools/browser/"] ||
        ![[NSUUID alloc] initWithUUIDString:[lines[1] lastPathComponent]]) {
        [self stop:@"invalid-approval-endpoint"];
        return;
    }
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    _session = [NSURLSession sessionWithConfiguration:config];
    NSString *path = self.testLaunchEndpoint ? lines[1] : @"/devtools/browser";
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"ws://127.0.0.1:%@%@", port, path]];
    _socket = [_session webSocketTaskWithURL:url];
    Log(@"cdp-ws-awaiting-approval", @{@"idleSeconds": @5});
    [_socket resume];
    [self receive];
    [self resolveTarget];
}

- (void)stop:(NSString *)reason {
    Log(@"cdp-ws-stopped", @{@"reason": reason, @"reconnect": @NO});
    [_socket cancelWithCloseCode:NSURLSessionWebSocketCloseCodeGoingAway reason:nil];
    [_session invalidateAndCancel];
    _socket = nil;
    [_pending removeAllObjects];
    [_input removeAllObjects];
    _frame = nil;
    if (self.frameChanged) self.frameChanged();
}

- (void)receive {
    __weak CDPWebSocketRelay *weak = self;
    [_socket receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            CDPWebSocketRelay *relay = weak;
            if (!relay || !relay->_socket) return;
            if (error) { [relay stop:@"connection-closed"]; return; }
            NSData *data = message.data ?: [message.string dataUsingEncoding:NSUTF8StringEncoding];
            id row = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
            if ([row isKindOfClass:NSDictionary.class]) [relay received:row];
            [relay receive];
        });
    }];
}

- (void)command:(NSString *)method params:(NSDictionary *)params session:(NSString *)session reply:(CDPReply)reply {
    if (!_socket) { if (reply) reply(nil); return; }
    NSNumber *identity = @(++_commandID);
    NSMutableDictionary *row = [@{@"id": identity, @"method": method, @"params": params ?: @{}} mutableCopy];
    if (session) row[@"sessionId"] = session;
    if (reply) _pending[identity] = reply;
    NSData *data = [NSJSONSerialization dataWithJSONObject:row options:0 error:NULL];
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    __weak CDPWebSocketRelay *weak = self;
    [_socket sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithString:json]
       completionHandler:^(NSError *error) {
        if (error) dispatch_async(dispatch_get_main_queue(), ^{
            CDPWebSocketRelay *relay = weak;
            if (relay && relay->_socket) [relay stop:@"send-failed"];
        });
    }];
}

- (void)page:(NSString *)method params:(NSDictionary *)params reply:(CDPReply)reply {
    [self command:method params:params session:_pageSession reply:reply];
}

- (void)received:(NSDictionary *)row {
    NSNumber *identity = row[@"id"];
    if (identity) {
        CDPReply reply = _pending[identity];
        [_pending removeObjectForKey:identity];
        if (reply) reply(row[@"error"] ? nil : row[@"result"]);
        return;
    }
    NSString *method = row[@"method"];
    NSDictionary *params = row[@"params"];
    if ([method isEqual:@"Target.detachedFromTarget"]) {
        NSString *session = params[@"sessionId"];
        [_pageSessions removeObjectsForKeys:[_pageSessions allKeysForObject:session]];
        if ([session isEqual:_pageSession]) [self stop:@"target-detached"];
    } else if (([method isEqual:@"Target.targetCreated"] || [method isEqual:@"Target.targetInfoChanged"]) && _openingURL) {
        NSDictionary *info = params[@"targetInfo"];
        if ([info[@"type"] isEqual:@"page"] && ![info[@"targetId"] isEqual:_target] && [info[@"url"] isEqual:_openingURL]) {
            _openingURL = nil;
            [self recordOpenedTarget:info[@"targetId"]];
        }
    } else if ([_pageSession isEqual:row[@"sessionId"]]) {
        if ([method isEqual:@"Page.screencastFrame"]) {
            [self page:@"Page.screencastFrameAck" params:@{@"sessionId": params[@"sessionId"]} reply:nil];
            NSString *encoded = params[@"data"];
            NSData *data = encoded ? [[NSData alloc] initWithBase64EncodedString:encoded options:0] : nil;
            if (data && ![_lastScreencast isEqual:data]) {
                _lastCastChange = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                [self showImage:encoded source:@"cdp-frame"];
                _lastScreencast = data;
            }
        } else if ([method isEqual:@"Page.javascriptDialogOpening"]) {
            _dialogType = params[@"type"];
            ++_dialogID;
            _handlingDialog = NO;
            Log(@"cdp-ws-dialog-open", @{@"type": _dialogType ?: @"unknown"});
            [self pumpInput];
        } else if ([method isEqual:@"Page.javascriptDialogClosed"]) {
            _dialogType = nil;
            _handlingDialog = NO;
        }
    }
}

- (void)resolveTarget {
    [self command:@"Target.getTargets" params:nil session:nil reply:^(NSDictionary *result) {
        NSMutableArray *matches = [NSMutableArray array];
        for (NSDictionary *info in result[@"targetInfos"]) {
            if ([info[@"type"] isEqual:@"page"] && [info[@"url"] isEqual:self->_targetURL])
                [matches addObject:info];
        }
        if (matches.count != 1) { [self stop:@"target-not-unique"]; return; }
        NSDictionary *target = matches.firstObject;
        self->_target = target[@"targetId"];
        self->_browserContext = target[@"browserContextId"];
        [self command:@"Browser.getWindowForTarget" params:@{@"targetId": self->_target} session:nil
                reply:^(NSDictionary *window) {
            NSDictionary *b = window[@"bounds"];
            NSRect expected = self->_bounds;
            if (!window[@"windowId"] || !b[@"left"] || !b[@"top"] || !b[@"width"] || !b[@"height"] ||
                fabs([b[@"left"] doubleValue] - expected.origin.x) > 3 ||
                fabs([b[@"top"] doubleValue] - expected.origin.y) > 3 ||
                fabs([b[@"width"] doubleValue] - expected.size.width) > 3 ||
                fabs([b[@"height"] doubleValue] - expected.size.height) > 3) {
                [self stop:@"window-bounds-mismatch"];
                return;
            }
            self->_windowID = window[@"windowId"];
            [self attachPage:self->_target reply:^(NSDictionary *attached) {
                self->_pageSession = attached[@"sessionId"];
                if (!self->_pageSession) { [self stop:@"attach-failed"]; return; }
                Log(@"cdp-ws-attached", @{@"windowId": self->_windowID});
                if (self->_testLink)
                    [self command:@"Target.setDiscoverTargets" params:@{@"discover": @YES} session:nil reply:nil];
                [self page:@"Page.enable" params:nil reply:^(NSDictionary *enabled) {
                    if (!enabled) { [self stop:@"page-unavailable"]; return; }
                    if (!self.nativeVideo) {
                        [self page:@"Page.startScreencast" params:@{@"format": @"png"} reply:nil];
                        [self capture:self->_pageSession];
                    }
                }];
            }];
        }];
    }];
}

- (void)attachPage:(NSString *)target reply:(CDPReply)reply {
    NSString *existing = _pageSessions[target];
    if (existing) { reply(@{@"sessionId": existing}); return; }
    [self command:@"Target.attachToTarget" params:@{@"targetId": target, @"flatten": @YES} session:nil
            reply:^(NSDictionary *result) {
        if (result[@"sessionId"]) self->_pageSessions[target] = result[@"sessionId"];
        reply(result);
    }];
}

- (void)recordOpenedTarget:(NSString *)target {
    [self command:@"Browser.getWindowForTarget" params:@{@"targetId": target} session:nil reply:^(NSDictionary *result) {
        BOOL matches = [result[@"windowId"] isEqual:self->_windowID];
        Log(@"cdp-ws-new-tab", @{@"windowId": result[@"windowId"] ?: NSNull.null, @"sourceWindowId": self->_windowID,
            @"sameWindow": @(matches)});
        if (matches) [self attachPage:target reply:^(NSDictionary *attached) {
            NSString *session = attached[@"sessionId"];
            if (session) Log(@"cdp-ws-multiplexed", @{@"distinctSession": @(![session isEqual:self->_pageSession])});
        }];
    }];
}

- (void)openLink:(NSString *)url reply:(CDPReply)reply {
    CGDirectDisplayID display = self.tabDisplay;
    CGRect workspace = CGDisplayBounds(display);
    if (!display || !CGDisplayIsActive(display) || CGDisplayIsMain(display) ||
        CGDisplayIsInMirrorSet(display) || CGRectIsEmpty(workspace)) {
        Log(@"cdp-ws-link-refused", @{@"reason": @"workspace-display-unavailable"});
        reply(nil);
        return;
    }
    CGRect requested = CGRectInset(workspace, 30, 35);
    NSNumber *sourceWindow = _windowID;
    NSMutableDictionary *parameters = [@{@"url": url, @"newWindow": @YES, @"background": @YES,
        @"left": @((NSInteger)requested.origin.x), @"top": @((NSInteger)requested.origin.y),
        @"width": @((NSInteger)requested.size.width), @"height": @((NSInteger)requested.size.height)} mutableCopy];
    if (_browserContext.length) parameters[@"browserContextId"] = _browserContext;
    [self command:@"Target.createTarget" params:parameters session:nil reply:^(NSDictionary *created) {
        NSString *target = created[@"targetId"];
        if (!target) { reply(nil); return; }
        [self command:@"Browser.getWindowForTarget" params:@{@"targetId": target} session:nil reply:^(NSDictionary *window) {
            NSNumber *windowID = window[@"windowId"];
            NSDictionary *bounds = window[@"bounds"];
            CGRect actual = CGRectMake([bounds[@"left"] doubleValue], [bounds[@"top"] doubleValue],
                [bounds[@"width"] doubleValue], [bounds[@"height"] doubleValue]);
            BOOL placed = windowID && ![sourceWindow isEqual:windowID] && !CGRectIsEmpty(actual) &&
                CGRectContainsRect(CGDisplayBounds(display), actual) && CGDisplayIsActive(display);
            Log(@"cdp-ws-virtual-tab", @{@"windowId": windowID ?: NSNull.null, @"sourceWindowId": sourceWindow,
                @"display": @(display), @"placed": @(placed), @"bounds": bounds ?: @{}});
            if (!placed) {
                [self command:@"Target.closeTarget" params:@{@"targetId": target} session:nil reply:nil];
                reply(nil);
                return;
            }
            [self attachPage:target reply:^(NSDictionary *attached) {
                NSString *session = attached[@"sessionId"];
                if (!session) { reply(nil); return; }
                [self command:@"Page.enable" params:nil session:session reply:^(NSDictionary *enabled) {
                    if (!enabled) { reply(nil); return; }
                    [self page:@"Page.stopScreencast" params:nil reply:nil];
                    self->_pageSession = session;
                    self->_target = target;
                    self->_windowID = windowID;
                    self->_lastImage = nil;
                    self->_lastScreencast = nil;
                    self->_lastCastChange = 0;
                    self->_frame = nil;
                    [self->_input removeAllObjects];
                    Log(@"cdp-ws-target-switched", @{@"windowId": windowID});
                    [self page:@"Page.startScreencast" params:@{@"format": @"png"} reply:nil];
                    [self capture:session];
                    reply(enabled);
                }];
            }];
        }];
    }];
}

- (void)capture:(NSString *)session {
    if (!_socket || ![_pageSession isEqual:session]) return;
    __weak CDPWebSocketRelay *weak = self;
    void (^schedule)(void) = ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [weak capture:session];
        });
    };
    if (_dialogType || clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - _lastCastChange < 350 * NSEC_PER_MSEC) {
        schedule();
        return;
    }
    [self page:@"Page.captureScreenshot" params:@{@"format": @"png", @"fromSurface": @YES} reply:^(NSDictionary *result) {
        CDPWebSocketRelay *relay = weak;
        if (relay && [relay->_pageSession isEqual:session]) {
            [relay showImage:result[@"data"] source:@"cdp-screenshot"];
            schedule();
        }
    }];
}

- (void)showImage:(NSString *)encoded source:(NSString *)source {
    if (!encoded.length) return;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
    if (!data || [_lastImage isEqual:data]) return;
    NSImage *image = [[NSImage alloc] initWithData:data];
    if (!image) return;
    _lastImage = data;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSMutableString *digest = [NSMutableString stringWithCapacity:64];
    for (NSUInteger i = 0; i < sizeof(hash); i++) [digest appendFormat:@"%02x", hash[i]];
    NSDictionary *evidence = @{@"hash": digest, @"sequence": @(++_frameID)};
    Log(source, evidence);
    _frame = image;
    if (self.frameChanged) self.frameChanged();
    Log(@"cdp-proxy-frame", evidence);
}

- (BOOL)streamsPointer { return YES; }

- (BOOL)executeIntent:(RelayIntent *)intent {
    if (!_socket || !_pageSession || (!self.nativeVideo && !_frame) || intent.kind == RelayTextWrite) return NO;
    BOOL release = intent.kind == RelayClick || intent.kind == RelayDrag;
    if (_input.count >= (release ? 32 : 31)) return NO;
    [_input addObject:intent];
    [self pumpInput];
    return YES;
}

- (void)pumpInput {
    if (!_socket) return;
    if (_dialogType) {
        if (_handlingDialog) return;
        while (_input.count) {
            RelayIntent *intent = _input.firstObject;
            [_input removeObjectAtIndex:0];
            if (intent.kind != RelayKeyDown || (intent.keyCode != kVK_Return && intent.keyCode != kVK_Escape)) continue;
            BOOL accept = intent.keyCode == kVK_Return;
            NSString *type = _dialogType;
            NSUInteger dialog = _dialogID;
            _handlingDialog = YES;
            [self page:@"Page.handleJavaScriptDialog" params:@{@"accept": @(accept)} reply:^(NSDictionary *result) {
                Log(@"cdp-ws-dialog-command", @{@"type": type, @"accepted": @(accept), @"ok": @(result != nil)});
                if (dialog == self->_dialogID && !result) {
                    self->_handlingDialog = NO;
                    [self pumpInput];
                }
            }];
            return;
        }
        return;
    }
    if (_runningInput || !_input.count) return;
    RelayIntent *intent = _input.firstObject;
    [_input removeObjectAtIndex:0];
    _runningInput = YES;
    [self runInput:intent reply:^(NSDictionary *result) {
        if (!result && self->_socket)
            Log(@"cdp-intent-unknown", @{@"id": @(intent.timestamp), @"replayed": @NO});
        self->_runningInput = NO;
        [self pumpInput];
    }];
}

- (void)runInput:(RelayIntent *)intent reply:(CDPReply)reply {
    NSUInteger modifiers = ((intent.modifiers & NSEventModifierFlagOption) ? 1 : 0) |
        ((intent.modifiers & NSEventModifierFlagControl) ? 2 : 0) |
        ((intent.modifiers & NSEventModifierFlagCommand) ? 4 : 0) |
        ((intent.modifiers & NSEventModifierFlagShift) ? 8 : 0);
    if (intent.kind == RelayKeyDown || intent.kind == RelayKeyUp) {
        [self sendKey:intent modifiers:modifiers reply:reply];
        return;
    }
    [self page:@"Page.getLayoutMetrics" params:nil reply:^(NSDictionary *metrics) {
        NSDictionary *viewport = metrics[@"cssVisualViewport"];
        CGFloat width = [viewport[@"clientWidth"] doubleValue], height = [viewport[@"clientHeight"] doubleValue];
        if (width <= 0 || height <= 0) { reply(nil); return; }
        NSPoint point = intent.targetPoint;
        CGFloat x = point.x * width, y = point.y * height;
        if (self.nativeVideo && self->_bounds.size.width > 0)
            y = height + (point.y - 1) * self->_bounds.size.height * width / self->_bounds.size.width;
        NSMutableDictionary *args = [@{@"x": @(x), @"y": @(y),
            @"modifiers": @(modifiers)} mutableCopy];
        if (intent.kind == RelayScroll) {
            [args addEntriesFromDictionary:@{@"type": @"mouseWheel", @"deltaX": @(intent.scrollDeltaX),
                @"deltaY": @(intent.scrollDelta)}];
        } else if (intent.kind == RelayPointerHover || intent.kind == RelayPointerMove) {
            BOOL drag = intent.kind == RelayPointerMove;
            if (drag != self->_mouseHeld) { reply(@{}); return; }
            [args addEntriesFromDictionary:@{@"type": @"mouseMoved",
                @"button": drag ? (self->_middleClick ? @"middle" : @"left") : @"none",
                @"buttons": @(drag ? (self->_middleClick ? 4 : 1) : 0)}];
        } else {
            BOOL down = intent.kind == RelayPointerDown;
            if (down) self->_pendingLink = nil;
            if (!down && self->_pendingLink) {
                NSString *link = self->_pendingLink;
                self->_pendingLink = nil;
                if (intent.kind == RelayClick) [self openLink:link reply:reply];
                else reply(@{});
                return;
            }
            if (!down && !self->_mouseHeld) { reply(@{}); return; }
            if (down && modifiers == 4) {
                NSString *lookup = [NSString stringWithFormat:
                    @"document.elementFromPoint(%f,%f)?.closest('a[href]')?.href", x, y];
                [self page:@"Runtime.evaluate" params:@{@"expression": lookup, @"returnByValue": @YES}
                      reply:^(NSDictionary *result) {
                    id href = result[@"result"][@"value"];
                    if (!result) { reply(nil); return; }
                    BOOL link = [href isKindOfClass:NSString.class] &&
                        ([href hasPrefix:@"https://"] || [href hasPrefix:@"http://"]);
                    if (link && !self->_testLink) {
                        self->_mouseHeld = NO;
                        self->_pendingLink = href;
                        reply(@{});
                        return;
                    }
                    self->_middleClick = link;
                    self->_openingURL = link ? href : nil;
                    self->_mouseHeld = YES;
                    [args addEntriesFromDictionary:@{@"type": @"mousePressed", @"button": link ? @"middle" : @"left",
                        @"modifiers": link ? @0 : @(modifiers), @"buttons": link ? @4 : @1, @"clickCount": @1}];
                    [self page:@"Input.dispatchMouseEvent" params:args reply:reply];
                }];
                return;
            }
            BOOL middle = !down && self->_middleClick;
            self->_mouseHeld = down;
            self->_middleClick = NO;
            [args addEntriesFromDictionary:@{@"type": down ? @"mousePressed" : @"mouseReleased",
                @"button": middle ? @"middle" : @"left", @"buttons": @(down ? 1 : 0),
                @"modifiers": middle ? @0 : @(modifiers), @"clickCount": @(MAX(1, intent.clickCount))}];
        }
        [self page:@"Input.dispatchMouseEvent" params:args reply:^(NSDictionary *result) {
            if (self.testLaunchEndpoint) Log(@"cdp-ws-test-pointer", @{@"type": args[@"type"], @"x": @(x),
                @"y": @(y), @"buttons": args[@"buttons"] ?: @0, @"ok": @(result != nil)});
            reply(result);
        }];
    }];
}

- (void)sendKey:(RelayIntent *)intent modifiers:(NSUInteger)modifiers reply:(CDPReply)reply {
    NSString *text = intent.text ?: @"";
    BOOL down = intent.kind == RelayKeyDown;
    if (down && text.length && !(modifiers & 7) &&
        [text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound) {
        [self page:@"Runtime.evaluate" params:@{@"expression": @"document.activeElement?.tagName === 'SELECT'",
            @"returnByValue": @YES} reply:^(NSDictionary *result) {
            if (!result) { reply(nil); return; }
            if (text.length == 1 && [result[@"result"][@"value"] isEqual:@YES])
                [self page:@"Input.dispatchKeyEvent" params:@{@"type": @"keyDown", @"key": text, @"text": text,
                    @"unmodifiedText": text, @"nativeVirtualKeyCode": @(intent.keyCode), @"modifiers": @(modifiers)}
                    reply:reply];
            else [self page:@"Input.insertText" params:@{@"text": text} reply:reply];
        }];
        return;
    }
    NSDictionary *keys = @{
        @(kVK_ANSI_A): @[@"a", @"KeyA", @65, @"SelectAll"], @(kVK_ANSI_C): @[@"c", @"KeyC", @67, @"Copy"],
        @(kVK_ANSI_V): @[@"v", @"KeyV", @86, @"Paste"], @(kVK_ANSI_Z): @[@"z", @"KeyZ", @90, @"Undo"],
        @(kVK_Return): @[@"Enter", @"Enter", @13], @(kVK_Tab): @[@"Tab", @"Tab", @9],
        @(kVK_Delete): @[@"Backspace", @"Backspace", @8], @(kVK_Escape): @[@"Escape", @"Escape", @27],
        @(kVK_LeftArrow): @[@"ArrowLeft", @"ArrowLeft", @37], @(kVK_RightArrow): @[@"ArrowRight", @"ArrowRight", @39],
        @(kVK_DownArrow): @[@"ArrowDown", @"ArrowDown", @40], @(kVK_UpArrow): @[@"ArrowUp", @"ArrowUp", @38]};
    NSArray *key = keys[@(intent.keyCode)];
    if (!key) { reply(@{}); return; }
    BOOL enter = down && intent.keyCode == kVK_Return;
    NSMutableDictionary *args = [@{@"type": enter ? @"keyDown" : down ? @"rawKeyDown" : @"keyUp",
        @"key": key[0], @"code": key[1], @"windowsVirtualKeyCode": key[2], @"nativeVirtualKeyCode": @(intent.keyCode),
        @"modifiers": @(modifiers)} mutableCopy];
    if (enter) [args addEntriesFromDictionary:@{@"text": @"\r", @"unmodifiedText": @"\r"}];
    if (down && modifiers == 4 && key.count == 4) args[@"commands"] = @[key[3]];
    if (enter && self.testSubmitTimeout && _pageSessions.count > 1) {
        self.testSubmitTimeout = NO;
        Log(@"cdp-ws-test-timeout-armed", @{@"id": @(intent.timestamp)});
        [self page:@"Input.dispatchKeyEvent" params:args reply:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            reply(nil);
        });
        return;
    }
    [self page:@"Input.dispatchKeyEvent" params:args reply:reply];
}
@end
