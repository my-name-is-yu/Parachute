#pragma once

#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <dlfcn.h>

struct Route {
    void (*post)(pid_t, CGEventRef);
    void (*locate)(CGEventRef, double, double);
    void (*stamp)(CGEventRef, uint32_t, int64_t);
    int (*copyRecord)(CGEventRef, void *, uint32_t);
    uint32_t (*recordLength)();
    int (*postRecord)(ProcessSerialNumber *, const void *);
    Route() {
        void *lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        post = reinterpret_cast<decltype(post)>(dlsym(lib, "SLEventPostToPid"));
        locate = reinterpret_cast<decltype(locate)>(dlsym(lib, "CGEventSetWindowLocation"));
        stamp = reinterpret_cast<decltype(stamp)>(dlsym(lib, "SLEventSetIntegerValueField"));
        copyRecord = reinterpret_cast<decltype(copyRecord)>(dlsym(lib, "SLEventGetEventRecord"));
        recordLength = reinterpret_cast<decltype(recordLength)>(dlsym(lib, "SLSEventRecordLength"));
        postRecord = reinterpret_cast<decltype(postRecord)>(dlsym(lib, "SLPSPostEventRecordTo"));
    }
    bool available() const { return post && locate && stamp; }
};

static int PostTargeted(NSString *route, const Route &sky, CGEventRef event, pid_t pid, CGWindowID wid,
                       CGPoint local, int64_t group) {
    CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointer, wid);
    CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, wid);
    if ([route isEqual:@"pid"]) {
        CGEventPostToPid(pid, event);
        return 0;
    }
    if (!sky.available()) return -1;
    CGEventType type = CGEventGetType(event);
    if (type != kCGEventScrollWheel) {
        const uint32_t fields[] = {0, 1, 3, 7};
        const int64_t values[] = {type == kCGEventMouseMoved || type == kCGEventLeftMouseDown ? 2 : 3,
            type == kCGEventMouseMoved ? 0 : 1, 0, 3};
        for (size_t i = 0; i < sizeof(fields)/sizeof(*fields); i++) sky.stamp(event, fields[i], values[i]);
    }
    const uint32_t routing[] = {40, 51, 58, 91, 92};
    const int64_t values[] = {pid, wid, group, wid, wid};
    for (size_t i = 0; i < sizeof(routing)/sizeof(*routing); i++) sky.stamp(event, routing[i], values[i]);
    sky.locate(event, local.x, local.y);
    if ([route isEqual:@"sky-flags"] || [route isEqual:@"sky-meta"]) CGEventSetFlags(event, 0x20000000);
    if ([route isEqual:@"sky-meta"] && type != kCGEventScrollWheel) {
        CGEventSetIntegerValueField(event, kCGMouseEventNumber, group & 0xffff);
        CGEventSetIntegerValueField(event, kCGMouseEventButtonNumber, kCGMouseButtonLeft);
        CGEventSetIntegerValueField(event, kCGMouseEventSubtype, kCGEventMouseSubtypeDefault);
    }
    if ([route isEqual:@"sky-annotated"]) {
        CGEventPost(kCGAnnotatedSessionEventTap, event);
    } else if ([route isEqual:@"sky-psn"] || [route isEqual:@"sky-record"]) {
        ProcessSerialNumber psn = {};
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        if (GetProcessForPID(pid, &psn) != noErr) return -2;
        if ([route isEqual:@"sky-psn"]) CGEventPostToPSN(&psn, event);
#pragma clang diagnostic pop
        if ([route isEqual:@"sky-record"]) {
            uint8_t record[0xf8] = {};
            if (!sky.copyRecord || !sky.recordLength || !sky.postRecord || sky.recordLength() != sizeof(record)) return -3;
            int status = sky.copyRecord(event, record, sizeof(record));
            return status ? status : sky.postRecord(&psn, record);
        }
    } else {
        sky.post(pid, event);
    }
    return 0;
}
