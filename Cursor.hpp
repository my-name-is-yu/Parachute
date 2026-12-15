#pragma once
#include <CoreGraphics/CoreGraphics.h>

// Only the two camera displays are excluded. Never change keyboard focus.
struct CameraCursor {
    CGDirectDisplayID mac, phone;
    CGDirectDisplayID lastDisplay = 0;
    CGPoint lastPoint = {};
    bool retry = false;
    unsigned still = 0;

    // Back off only after half a second at the same safe location.
    bool idle() const { return still >= 20; }
    void remember(CGDirectDisplayID id, CGPoint point) {
        if (id != lastDisplay || !CGPointEqualToPoint(point,lastPoint)) still = 0;
        else if (!idle()) ++still;
        lastDisplay = id;
        lastPoint = point;
        retry = false;
    }

    bool excluded(CGDirectDisplayID id) const { return id == mac || id == phone; }

    static CGDirectDisplayID displayAt(CGPoint point) {
        CGDirectDisplayID id = 0;
        uint32_t count = 0;
        return !CGGetDisplaysWithPoint(point,1,&id,&count) && count ? id : 0;
    }

    static void center() {
        CGDirectDisplayID ids[32], dest = CGMainDisplayID();
        uint32_t count = 0;
        if (!CGGetActiveDisplayList(32,ids,&count)) {
            for (uint32_t i=0; i<count; ++i)
                if (CGDisplayIsBuiltin(ids[i])) { dest = ids[i]; break; }
        }
        CGRect bounds = CGDisplayBounds(dest);
        CGWarpMouseCursorPosition(CGPointMake(CGRectGetMidX(bounds),CGRectGetMidY(bounds)));
    }

    void sample() {
        CGEventRef event = CGEventCreate(nullptr);
        if (!event) return;
        CGPoint point = CGEventGetLocation(event);
        CFRelease(event);
        auto id = displayAt(point);
        if (!id) return;
        if (!excluded(id)) {
            remember(id,point);
            return;
        }
        still = 0;
        if (retry || !lastDisplay || displayAt(lastPoint) != lastDisplay ||
            CGWarpMouseCursorPosition(lastPoint) != kCGErrorSuccess) center();
        retry = true;
    }
};
