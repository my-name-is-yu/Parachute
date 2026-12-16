#import "ChromeRelay.h"
#import <Network/Network.h>
#include <cmath>

static bool hasToken(NSString *actual, NSString *expected) {
    NSData *a = [actual dataUsingEncoding:NSUTF8StringEncoding];
    NSData *b = [expected dataUsingEncoding:NSUTF8StringEncoding];
    if (a.length != b.length) return false;
    const unsigned char *left = (const unsigned char *)a.bytes, *right = (const unsigned char *)b.bytes;
    unsigned char difference = 0;
    for (NSUInteger i = 0; i < b.length; ++i) difference |= left[i] ^ right[i];
    return difference == 0;
}

static BOOL validEvent(NSDictionary *event) {
    NSString *type = event[@"type"];
    if (![type isKindOfClass:NSString.class]) return NO;
    if ([type isEqualToString:@"text"])
        return [event[@"text"] isKindOfClass:NSString.class] && [event[@"text"] length] <= 4096;
    if ([type isEqualToString:@"navigate"]) {
        if (![event[@"url"] isKindOfClass:NSString.class]) return NO;
        NSURL *url = [NSURL URLWithString:event[@"url"]];
        return url.host.length && !url.user && !url.password &&
            [@[@"https", @"http"] containsObject:url.scheme.lowercaseString];
    }
    if ([@[@"back", @"forward", @"enter", @"inspect"] containsObject:type]) return YES;
    if (![@[@"down", @"drag", @"up", @"scroll"] containsObject:type]) return NO;
    NSArray *keys = [type isEqualToString:@"scroll"] ? @[@"x", @"y", @"deltaX", @"deltaY"] : @[@"x", @"y"];
    for (NSString *key in keys)
        if (![event[key] isKindOfClass:NSNumber.class] || fabs([event[key] doubleValue]) > 32768) return NO;
    return YES;
}

@implementation ChromeRelay {
    nw_listener_t _listener;
    NSMutableSet *_connections;
    NSString *_token;
    NSArray<NSDictionary *> *(^_targets)(void);
    NSMutableArray<NSDictionary *> *_events;
    NSString *_generation;
    NSDictionary *_result;
    NSMutableDictionary<NSString *, NSDictionary *> *_results;
    NSMutableArray<NSString *> *_resultOrder;
    NSTimeInterval _lastPoll;
    NSDictionary *_placement;
    void (^_placementCompletion)(NSDictionary *);
    NSString *_placementOwner;
    NSDictionary *_checkpoint;
    NSDictionary *_recoveryApproval;
    NSDictionary *(^_approveRecovery)(void);
}

- (instancetype)initWithTargets:(NSArray<NSDictionary *> *(^)(void))targets {
    if (!(self = [super init])) return nil;
    _targets = [targets copy];
    _connections = [NSMutableSet set];
    _token = [NSUUID.UUID.UUIDString stringByAppendingString:NSUUID.UUID.UUIDString];
    _events = [NSMutableArray array];
    _generation = NSUUID.UUID.UUIDString;
    _results = [NSMutableDictionary dictionary];
    _resultOrder = [NSMutableArray array];
    nw_parameters_t parameters = nw_parameters_create_secure_tcp(
        NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_local_endpoint(parameters, nw_endpoint_create_host("127.0.0.1", "0"));
    _listener = nw_listener_create(parameters);
    if (!_listener) return nil;
    nw_listener_set_queue(_listener, dispatch_get_main_queue());
    __weak ChromeRelay *weakSelf = self;
    nw_listener_set_new_connection_handler(_listener, ^(nw_connection_t connection) {
        ChromeRelay *strongSelf = weakSelf;
        if (strongSelf) [strongSelf accept:connection];
        else nw_connection_cancel(connection);
    });
    nw_listener_start(_listener);
    return self;
}

- (NSString *)pairing {
    uint16_t port = _listener ? nw_listener_get_port(_listener) : 0;
    return port ? [NSString stringWithFormat:@"http://127.0.0.1:%u %@", port, _token] : nil;
}

- (void)removeTarget:(NSNumber *)window {
    NSIndexSet *removed = [_events indexesOfObjectsPassingTest:^BOOL(NSDictionary *command, NSUInteger, BOOL *) {
        return [command[@"event"][@"window"] isEqual:window];
    }];
    [_events removeObjectsAtIndexes:removed];
}

- (void)finishPlacement:(NSDictionary *)result {
    auto completion = _placementCompletion;
    if (_recoveryApproval && [result[@"recovered"] isEqual:@YES]) {
        NSMutableDictionary *verified = [result mutableCopy];
        verified[@"verifiedWindow"] = _recoveryApproval;
        result = verified;
    }
    _placementCompletion = nil;
    _placement = nil;
    _placementOwner = nil;
    _checkpoint = nil;
    _recoveryApproval = nil;
    _approveRecovery = nil;
    if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
}

- (BOOL)interruptedPlacement {
    return _checkpoint && NSProcessInfo.processInfo.systemUptime - _lastPoll >= 8;
}

- (BOOL)transplant:(NSDictionary *)placement approveRecovery:(NSDictionary *(^)(void))approve
        completion:(void (^)(NSDictionary *))completion {
    if (_placement || !_listener || !_lastPoll || NSProcessInfo.processInfo.systemUptime - _lastPoll >= 2) return NO;
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSMutableDictionary *job = [placement mutableCopy];
    job[@"id"] = identifier;
    _placement = job;
    _placementCompletion = [completion copy];
    _approveRecovery = [approve copy];
    __weak ChromeRelay *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        ChromeRelay *relay = weakSelf;
        if (relay && !relay->_checkpoint && [relay->_placement[@"id"] isEqual:identifier])
            [relay finishPlacement:nil];
    });
    return YES;
}

- (void)stop {
    if (_listener) nw_listener_cancel(_listener);
    _listener = nil;
    for (id connection in _connections) nw_connection_cancel(connection);
    [_connections removeAllObjects];
    [_events removeAllObjects];
    [self finishPlacement:nil];
}

- (void)dealloc { [self stop]; }

- (void)accept:(nw_connection_t)connection {
    if (!_listener || _connections.count >= 12) {
        nw_connection_cancel(connection);
        return;
    }
    [_connections addObject:connection];
    nw_connection_set_queue(connection, dispatch_get_main_queue());
    nw_connection_start(connection);
    [self receive:connection data:[NSMutableData data]];
    __weak ChromeRelay *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [weakSelf close:connection];
    });
}

- (void)close:(nw_connection_t)connection {
    if (![_connections containsObject:connection]) return;
    [_connections removeObject:connection];
    nw_connection_cancel(connection);
}

- (void)respond:(nw_connection_t)connection status:(NSInteger)status body:(NSDictionary *)body {
    NSData *json = [NSJSONSerialization dataWithJSONObject:body options:0 error:nullptr];
    if (!json) {
        [self close:connection];
        return;
    }
    NSString *header = [NSString stringWithFormat:
        @"HTTP/1.1 %ld %@\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
        (long)status, status < 300 ? @"OK" : @"Rejected", (unsigned long)json.length];
    NSMutableData *data = [NSMutableData dataWithData:[header dataUsingEncoding:NSUTF8StringEncoding]];
    [data appendData:json];
    dispatch_data_t payload = dispatch_data_create(data.bytes, data.length, dispatch_get_main_queue(), ^{ (void)data; });
    __weak ChromeRelay *weakSelf = self;
    nw_connection_send(connection, payload, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t) {
        [weakSelf close:connection];
    });
}

- (void)receive:(nw_connection_t)connection data:(NSMutableData *)data {
    __weak ChromeRelay *weakSelf = self;
    nw_connection_receive(connection, 1, 8192, ^(dispatch_data_t chunk, nw_content_context_t, bool done, nw_error_t error) {
        ChromeRelay *self = weakSelf;
        if (!self || error) { [self close:connection]; return; }
        if (chunk) dispatch_data_apply(chunk, ^bool(dispatch_data_t, size_t, const void *bytes, size_t size) {
            [data appendBytes:bytes length:size];
            return true;
        });
        if (data.length > 32768) { [self close:connection]; return; }
        NSData *separator = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];
        NSRange split = [data rangeOfData:separator options:0 range:NSMakeRange(0, data.length)];
        if (split.location == NSNotFound) {
            if (done || data.length > 8192) [self close:connection];
            else [self receive:connection data:data];
            return;
        }
        NSString *head = [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, split.location)]
                                              encoding:NSASCIIStringEncoding];
        NSArray *lines = [head componentsSeparatedByString:@"\r\n"];
        NSMutableDictionary *headers = [NSMutableDictionary dictionary];
        for (NSUInteger i = 1; i < lines.count; ++i) {
            NSString *line = lines[i];
            NSRange colon = [line rangeOfString:@":"];
            if (colon.location == NSNotFound) { [self close:connection]; return; }
            NSString *key = [line substringToIndex:colon.location].lowercaseString;
            if (headers[key]) { [self close:connection]; return; }
            headers[key] = [[line substringFromIndex:colon.location+1]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        }
        if (!hasToken(headers[@"authorization"], [@"Bearer " stringByAppendingString:self->_token])) {
            [self respond:connection status:401 body:@{@"error":@"unauthorized"}];
            return;
        }
        NSString *length = headers[@"content-length"] ?: @"0";
        if (headers[@"transfer-encoding"] || length.length > 5 ||
            [length rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) {
            [self close:connection];
            return;
        }
        NSUInteger size = length.integerValue, offset = NSMaxRange(split);
        if (size > 16384) { [self close:connection]; return; }
        if (data.length < offset + size) {
            if (done) [self close:connection];
            else [self receive:connection data:data];
            return;
        }
        NSArray *request = [lines.firstObject componentsSeparatedByString:@" "];
        if (request.count != 3 || data.length != offset + size) { [self close:connection]; return; }
        id body = size ? [NSJSONSerialization JSONObjectWithData:[data subdataWithRange:NSMakeRange(offset, size)]
                                                          options:0 error:nullptr] : @{};
        if (![body isKindOfClass:NSDictionary.class]) {
            [self respond:connection status:400 body:@{@"error":@"expected JSON object"}];
            return;
        }
        [self handle:request[0] path:request[1] body:body connection:connection];
    });
}

- (void)handle:(NSString *)method path:(NSString *)path body:(NSDictionary *)body
    connection:(nw_connection_t)connection {
    if ([method isEqualToString:@"POST"] && [path isEqualToString:@"/placement"]) {
        BOOL owner = _placementOwner && [body[@"owner"] isEqual:_placementOwner] &&
            [body[@"id"] isEqual:_placement[@"id"]];
        if (owner && [body[@"checkpoint"] isKindOfClass:NSDictionary.class] && !_checkpoint) {
            _checkpoint = [body[@"checkpoint"] copy];
            [self respond:connection status:200 body:@{}];
        } else if (owner && _checkpoint && _approveRecovery && [body[@"verify"] isEqual:@YES]) {
            NSDictionary *verified = _approveRecovery();
            if (verified && (!_recoveryApproval || [_recoveryApproval isEqual:verified])) {
                if (![body[@"preflight"] isEqual:@YES]) _recoveryApproval = verified;
            }
            else verified = nil;
            [self respond:connection status:verified ? 200 : 409 body:verified ?: @{}];
        } else {
            [self respond:connection status:409 body:@{}];
        }
        return;
    }
    if ([method isEqualToString:@"GET"] && [path hasPrefix:@"/result/"]) {
        NSDictionary *result = _results[[path substringFromIndex:8]];
        [self respond:connection status:result ? 200 : 404 body:result ?: @{@"error":@"result unavailable"}];
        return;
    }
    NSArray<NSDictionary *> *registrations = _targets();
    NSMutableArray<NSDictionary *> *targets = [NSMutableArray array];
    for (NSDictionary *target in registrations) {
        if (target[@"bounds"]) [targets addObject:@{@"window":target[@"window"], @"bounds":target[@"bounds"]}];
    }
    NSSet *windows = [NSSet setWithArray:[targets valueForKey:@"window"]];
    if ([method isEqualToString:@"POST"] && [path isEqualToString:@"/poll"]) {
        _lastPoll = NSProcessInfo.processInfo.systemUptime;
        id placementResult = body[@"placementResult"];
        if (_placementOwner && [body[@"owner"] isEqual:_placementOwner] && [body[@"generation"] isEqual:_generation] &&
            [placementResult isKindOfClass:NSDictionary.class] &&
            [placementResult[@"id"] isEqual:_placement[@"id"]]) [self finishPlacement:placementResult];
        NSArray *results = body[@"results"];
        if ([body[@"generation"] isEqual:_generation] && [results isKindOfClass:NSArray.class]) {
            for (id result in results) {
                if (![result isKindOfClass:NSDictionary.class]) continue;
                NSString *identifier = result[@"id"];
                if (![identifier isKindOfClass:NSString.class] || ![[NSUUID alloc] initWithUUIDString:identifier] ||
                    _results[identifier]) continue;
                _result = _results[identifier] = result;
                [_resultOrder addObject:identifier];
                if (_resultOrder.count > 64) {
                    [_results removeObjectForKey:_resultOrder.firstObject];
                    [_resultOrder removeObjectAtIndex:0];
                }
            }
        }
        NSMutableArray *commands = [NSMutableArray array];
        NSMutableSet *drained = [NSMutableSet set];
        NSIndexSet *sent = [_events indexesOfObjectsPassingTest:^BOOL(NSDictionary *command, NSUInteger, BOOL *) {
            NSNumber *window = command[@"event"][@"window"];
            if ([drained containsObject:window]) return NO;
            [drained addObject:window];
            [commands addObject:command];
            return YES;
        }];
        [_events removeObjectsAtIndexes:sent];
        NSMutableDictionary *response = [@{@"generation":_generation,
            @"targets":registrations, @"commands":commands} mutableCopy];
        NSString *owner = [body[@"owner"] isKindOfClass:NSString.class] ? body[@"owner"] : nil;
        if (_placement && owner.length && ![owner isEqual:_placementOwner] &&
            [body[@"generation"] isEqual:_generation]) {
            if (!_placementOwner || (_checkpoint && !_recoveryApproval)) {
                NSMutableDictionary *job = [_placement mutableCopy];
                job[@"checkpoint"] = _checkpoint;
                response[@"placement"] = job;
                _placementOwner = [owner copy];
            } else if (_checkpoint) {
                [self finishPlacement:nil];
            }
        }
        [self respond:connection status:200 body:response];
    } else if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/state"]) {
        BOOL connected = _lastPoll > 0 && NSProcessInfo.processInfo.systemUptime - _lastPoll < 2;
        [self respond:connection status:200 body:@{@"connected":@(connected),
            @"target":targets.count == 1 ? targets.firstObject : NSNull.null, @"targets":targets,
            @"lastResult":_result ?: NSNull.null}];
    } else if ([method isEqualToString:@"POST"] && [path isEqualToString:@"/relay"]) {
        if (!validEvent(body) || !body[@"window"] || ![windows containsObject:body[@"window"]]) {
            [self respond:connection status:400 body:@{@"error":@"invalid event or unregistered window"}];
        } else if (_events.count >= 64 || !_lastPoll || NSProcessInfo.processInfo.systemUptime - _lastPoll >= 2) {
            [self respond:connection status:409 body:@{@"error":@"relay unavailable"}];
        } else {
            NSString *identifier = NSUUID.UUID.UUIDString;
            [_events addObject:@{@"id":identifier, @"event":body}];
            [self respond:connection status:202 body:@{@"id":identifier}];
        }
    } else {
        [self respond:connection status:404 body:@{@"error":@"not found"}];
    }
}
@end
