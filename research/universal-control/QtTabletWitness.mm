#include <QtWidgets/QApplication>
#include <QtWidgets/QWidget>
#include <QtGui/QTabletEvent>
#import <AppKit/AppKit.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <libproc.h>
#include <unistd.h>

static NSString *const title = @"Parachute disposable Qt tablet witness";
static constexpr int deviceID = 0xe6a1;
static constexpr int64_t uid = 0x504352540001;

static const char *eventName(QEvent::Type type)
{
    switch (type) {
    case QEvent::TabletEnterProximity: return "tablet-enter";
    case QEvent::TabletLeaveProximity: return "tablet-leave";
    case QEvent::TabletPress: return "tablet-press";
    case QEvent::TabletMove: return "tablet-move";
    case QEvent::TabletRelease: return "tablet-release";
    case QEvent::MouseButtonPress: return "mouse-press";
    case QEvent::MouseMove: return "mouse-move";
    case QEvent::MouseButtonRelease: return "mouse-release";
    default: return nullptr;
    }
}

class Witness final : public QApplication {
public:
    using QApplication::QApplication;
    bool notify(QObject *receiver, QEvent *event) override
    {
        if ((receiver == this || qobject_cast<QWidget *>(receiver)) && eventName(event->type())) {
            switch (event->type()) {
            case QEvent::TabletEnterProximity:
            case QEvent::TabletLeaveProximity:
            case QEvent::TabletPress:
            case QEvent::TabletMove:
            case QEvent::TabletRelease: {
                auto *tablet = static_cast<QTabletEvent *>(event);
                std::printf("qt %s uid=%lld pressure=%.3f pos=%.1f,%.1f\n", eventName(event->type()),
                            tablet->uniqueId(), tablet->pressure(), tablet->posF().x(), tablet->posF().y());
                break;
            }
            default: {
                auto *mouse = static_cast<QMouseEvent *>(event);
                std::printf("qt %s source=%d pos=%.1f,%.1f\n", eventName(event->type()),
                            int(mouse->source()), mouse->localPos().x(), mouse->localPos().y());
            }
            }
            event->accept();
            return true;
        }
        return QApplication::notify(receiver, event);
    }
};

static CGRect verifiedWindow(pid_t pid, CGWindowID wid, CGDirectDisplayID display)
{
    char ownPath[PROC_PIDPATHINFO_MAXSIZE], targetPath[PROC_PIDPATHINFO_MAXSIZE];
    if (pid <= 0 || pid == getpid() || !proc_pidpath(getpid(), ownPath, sizeof ownPath)
        || !proc_pidpath(pid, targetPath, sizeof targetPath) || strcmp(ownPath, targetPath)
        || !CGDisplayIsActive(display) || display == CGMainDisplayID())
        return CGRectNull;
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, wid));
    for (NSDictionary *row in rows) {
        if ([row[(id)kCGWindowNumber] unsignedIntValue] != wid
            || [row[(id)kCGWindowOwnerPID] intValue] != pid
            || ![row[(id)kCGWindowName] isEqualToString:title])
            continue;
        CGRect bounds;
        if (CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)row[(id)kCGWindowBounds], &bounds)
            && CGRectContainsRect(CGDisplayBounds(display), bounds)
            && !CGRectIntersectsRect(CGDisplayBounds(CGMainDisplayID()), bounds))
            return bounds;
    }
    return CGRectNull;
}

static int sendTrial(pid_t pid, CGWindowID wid, CGDirectDisplayID display, bool enter)
{
    CGRect bounds = verifiedWindow(pid, wid, display);
    if (CGRectIsNull(bounds) || !CGPreflightPostEventAccess())
        return 2;
    void *sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
    if (!sky)
        return 2;
    auto post = reinterpret_cast<void (*)(pid_t, CGEventRef)>(dlsym(sky, "SLEventPostToPid"));
    auto set = reinterpret_cast<void (*)(CGEventRef, uint32_t, int64_t)>(dlsym(sky, "SLEventSetIntegerValueField"));
    auto locate = reinterpret_cast<void (*)(CGEventRef, double, double)>(dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation"));
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    if (!post || !set || !locate || !source)
        return 2;
    auto step = [&](CGEventType type, double x, bool entering = false) {
        if (!CGRectEqualToRect(bounds, verifiedWindow(pid, wid, display)))
            return false;
        constexpr double y = 140;
        CGPoint screen = CGPointMake(bounds.origin.x + x, bounds.origin.y + y);
        CGEventRef event = CGEventCreateMouseEvent(source, kCGEventMouseMoved, screen, kCGMouseButtonLeft);
        if (!event)
            return false;
        CGEventSetType(event, type);
        locate(event, x, y);
        set(event, 40, pid);
        for (uint32_t field : {51, 52, 91, 92})
            set(event, field, wid);
        CGEventSetIntegerValueField(event, kCGEventSourceUserData, uid);
        if (type == kCGEventTabletProximity) {
            CGEventSetIntegerValueField(event, kCGTabletProximityEventDeviceID, deviceID);
            CGEventSetIntegerValueField(event, kCGTabletProximityEventVendorPointerType, 2);
            CGEventSetIntegerValueField(event, kCGTabletProximityEventVendorUniqueID, uid);
            CGEventSetIntegerValueField(event, kCGTabletProximityEventPointerType, NSPointingDeviceTypePen);
            CGEventSetIntegerValueField(event, kCGTabletProximityEventEnterProximity, entering);
        } else {
            set(event, kCGMouseEventSubtype, kCGEventMouseSubtypeTabletPoint);
            set(event, kCGMouseEventClickState, 1);
            CGEventSetIntegerValueField(event, kCGTabletEventDeviceID, deviceID);
            const double pressure = type == kCGEventLeftMouseUp ? 0 : 0.5;
            CGEventSetDoubleValueField(event, kCGMouseEventPressure, pressure);
            CGEventSetDoubleValueField(event, kCGTabletEventPointPressure, pressure);
        }
        post(pid, event);
        CFRelease(event);
        std::printf("post type=%u x=%.0f enter=%d\n", type, x, entering);
        usleep(180000);
        return true;
    };
    if (enter) {
        if (!step(kCGEventTabletProximity, 120, true)) {
            CFRelease(source);
            return 3;
        }
    } else {
        usleep(180000);
    }
    const bool stroke = step(kCGEventLeftMouseDown, 120) && step(kCGEventLeftMouseDragged, 150)
        && step(kCGEventLeftMouseUp, 150);
    const bool leave = step(kCGEventTabletProximity, 150);
    const bool tail = leave && step(kCGEventLeftMouseDown, 150) && step(kCGEventLeftMouseUp, 150);
    CFRelease(source);
    return stroke && tail ? 0 : 3;
}

int main(int argc, char **argv)
{
    setvbuf(stdout, nullptr, _IOLBF, 0);
    @autoreleasepool {
        if (argc == 5 && (strcmp(argv[4], "enter") == 0 || strcmp(argv[4], "no-enter") == 0))
            return sendTrial(atoi(argv[1]), strtoul(argv[2], nullptr, 10),
                             strtoul(argv[3], nullptr, 10), strcmp(argv[4], "enter") == 0);
        if (argc != 1)
            return 64;
        Witness app(argc, argv);
        QWidget window;
        window.setWindowTitle(QString::fromNSString(title));
        window.setMouseTracking(true);
        window.resize(400, 300);
        window.show();
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskTabletProximity | NSEventMaskTabletPoint
            | NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp
            handler:^NSEvent *(NSEvent *event) {
                const bool proximity = event.type == NSEventTypeTabletProximity;
                if (proximity || event.type == NSEventTypeTabletPoint || event.subtype == NSEventSubtypeTabletPoint)
                    std::printf("native type=%lu id=%ld entering=%d pressure=%.3f\n", event.type, event.deviceID,
                                proximity && event.enteringProximity, proximity ? 0 : event.pressure);
                return event;
            }];
        std::printf("ready pid=%d qt=%s\n", getpid(), qVersion());
        return app.exec();
    }
}
