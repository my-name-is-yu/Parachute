#import <CommonCrypto/CommonDigest.h>

@protocol CDPVideoRelay <RelayExecutor>
@property(nonatomic, readonly) NSImage *frame;
@property(nonatomic, copy) void (^frameChanged)(void);
- (void)startWithBounds:(NSRect)bounds;
@optional
- (BOOL)streamsPointer;
@end

@interface CDPRelay : NSObject <CDPVideoRelay>
@property(nonatomic, readonly) NSImage *frame;
@property(nonatomic, copy) void (^frameChanged)(void);
- (instancetype)initWithPairing:(NSString *)path;
@end

@implementation CDPRelay {
    NSURL *_url;
    NSString *_token;
    NSURLSession *_session;
    NSMutableArray<NSDictionary *> *_queue;
    BOOL _sending;
    NSUInteger _sequence;
}
- (instancetype)initWithPairing:(NSString *)path {
    self = [super init];
    if (!self) return nil;
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
    if (![attributes[NSFileType] isEqual:NSFileTypeRegular] ||
        ([attributes[NSFilePosixPermissions] unsignedIntValue] & 077) ||
        [attributes[NSFileSize] unsignedIntegerValue] > 4096) return nil;
    NSData *data = [NSData dataWithContentsOfFile:path];
    id config = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![config isKindOfClass:NSDictionary.class] || ![config[@"url"] isKindOfClass:NSString.class] ||
        ![config[@"token"] isKindOfClass:NSString.class]) return nil;
    NSURLComponents *components = [NSURLComponents componentsWithString:config[@"url"]];
    if (![components.scheme isEqual:@"http"] || ![components.host isEqual:@"127.0.0.1"] ||
        ![components.path isEqual:@"/"] || !components.port || components.user || components.password ||
        components.query || components.fragment || [config[@"token"] length] != 64) return nil;
    _url = components.URL;
    _token = config[@"token"];
    NSURLSessionConfiguration *settings = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    settings.timeoutIntervalForRequest = 1;
    _session = [NSURLSession sessionWithConfiguration:settings];
    _queue = [NSMutableArray array];
    return self;
}
- (NSMutableURLRequest *)request:(NSString *)path {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:path relativeToURL:_url]];
    [request setValue:[@"Bearer " stringByAppendingString:_token] forHTTPHeaderField:@"Authorization"];
    return request;
}
- (void)startWithBounds:(NSRect)bounds {
    NSMutableURLRequest *request = [self request:@"target"];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@[@(bounds.origin.x), @(bounds.origin.y),
        @(bounds.size.width), @(bounds.size.height)] options:0 error:NULL];
    [[_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!error && ((NSHTTPURLResponse *)response).statusCode == 204)
            dispatch_async(dispatch_get_main_queue(), ^{ [self poll]; });
    }] resume];
}
- (void)poll {
    NSMutableURLRequest *request = [self request:[NSString stringWithFormat:@"frame?after=%lu", (unsigned long)_sequence]];
    __weak CDPRelay *weak = self;
    [[_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            CDPRelay *relay = weak;
            if (!relay) return;
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            NSUInteger sequence = [[http valueForHTTPHeaderField:@"X-Frame"] longLongValue];
            if (!error && http.statusCode == 200 && sequence != relay->_sequence) {
                NSImage *image = [[NSImage alloc] initWithData:data];
                if (image) {
                    relay->_frame = image;
                    relay->_sequence = sequence;
                    if (relay.frameChanged) relay.frameChanged();
                    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
                    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
                    NSMutableString *digest = [NSMutableString stringWithCapacity:64];
                    for (NSUInteger i = 0; i < sizeof(hash); i++) [digest appendFormat:@"%02x", hash[i]];
                    Log(@"cdp-proxy-frame", @{@"hash": digest, @"sequence": @(sequence)});
                }
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 35 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                [weak poll];
            });
        });
    }] resume];
}
- (void)sendNext {
    if (_sending || !_queue.count) return;
    _sending = YES;
    NSDictionary *row = _queue.firstObject;
    [_queue removeObjectAtIndex:0];
    NSMutableURLRequest *request = [self request:@"intent"];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:row options:0 error:NULL];
    [[_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error || ((NSHTTPURLResponse *)response).statusCode != 204)
                Log(@"cdp-intent-unknown", @{@"id": row[@"id"], @"replayed": @NO});
            self->_sending = NO;
            [self sendNext];
        });
    }] resume];
}
- (BOOL)executeIntent:(RelayIntent *)intent {
    NSString *kind = nil;
    switch (intent.kind) {
        case RelayPointerDown: kind = @"down"; break;
        case RelayClick: case RelayDrag: kind = @"up"; break;
        case RelayScroll: kind = @"wheel"; break;
        case RelayKeyDown: kind = @"keyDown"; break;
        case RelayKeyUp: kind = @"keyUp"; break;
        case RelayTextWrite: case RelayPointerHover: case RelayPointerMove: return NO;
    }
    if (!_frame || _queue.count >= 64) return NO;
    NSUInteger flags = ((intent.modifiers & NSEventModifierFlagOption) ? 1 : 0) |
        ((intent.modifiers & NSEventModifierFlagControl) ? 2 : 0) |
        ((intent.modifiers & NSEventModifierFlagCommand) ? 4 : 0) |
        ((intent.modifiers & NSEventModifierFlagShift) ? 8 : 0);
    NSMutableArray *path = [NSMutableArray array];
    for (NSValue *value in intent.dragPath) {
        NSPoint p = value.pointValue;
        [path addObject:@[@(p.x), @(p.y)]];
    }
    [_queue addObject:@{@"kind": kind, @"point": @[@(intent.targetPoint.x), @(intent.targetPoint.y)],
        @"path": path, @"clicks": @(MAX(1, intent.clickCount)), @"modifiers": @(flags),
        @"keyCode": @(intent.keyCode), @"text": intent.text ?: @"", @"dy": @(intent.scrollDelta), @"dx": @(intent.scrollDeltaX),
        @"id": @(intent.timestamp), @"sent": @((uint64_t)(NSDate.date.timeIntervalSince1970 * 1000))}];
    [self sendNext];
    return YES;
}
@end
