#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <algorithm>
#include <cmath>

namespace layout {
constexpr double iconSize = 48;
constexpr double margin = 12;
constexpr double smallWidth = 320, largeWidth = 560;
inline CGRect fit(CGRect rect, CGRect area) {
    rect.origin.x = std::clamp(rect.origin.x, CGRectGetMinX(area),
        std::max(CGRectGetMinX(area), CGRectGetMaxX(area) - rect.size.width));
    rect.origin.y = std::clamp(rect.origin.y, CGRectGetMinY(area),
        std::max(CGRectGetMinY(area), CGRectGetMaxY(area) - rect.size.height));
    return rect;
}
inline CGRect resize(CGRect initial, CGRect area, bool left, bool bottom, double dx, double dy) {
    const double x = left ? CGRectGetMaxX(initial) : CGRectGetMinX(initial);
    const double y = bottom ? CGRectGetMaxY(initial) : CGRectGetMinY(initial);
    const double maxW = left ? x - CGRectGetMinX(area) : CGRectGetMaxX(area) - x;
    const double maxH = bottom ? y - CGRectGetMinY(area) : CGRectGetMaxY(area) - y;
    const double limit = std::max(1., std::min(maxW, maxH * 16/9));
    const double delta = ((left ? -dx : dx) + (bottom ? -dy : dy)*9/16) / (1+81./256);
    const double w = std::clamp(initial.size.width + delta, std::min(192.,limit), limit);
    const double h = w*9/16;
    return CGRectMake(left ? x-w : x, bottom ? y-h : y, w,h);
}
// Resize from one edge while keeping 16:9. The opposite edge and the vertical
// (or horizontal) side named by left/bottom stay anchored.
inline CGRect resizeEdge(CGRect initial, CGRect area, bool horizontal, bool left, bool bottom, double dx, double dy) {
    const double delta = horizontal ? (left ? -dx : dx) : (bottom ? -dy : dy)*16/9;
    const double x = left ? CGRectGetMaxX(initial) : CGRectGetMinX(initial);
    const double y = bottom ? CGRectGetMaxY(initial) : CGRectGetMinY(initial);
    const double maxW = left ? x - CGRectGetMinX(area) : CGRectGetMaxX(area) - x;
    const double maxH = bottom ? y - CGRectGetMinY(area) : CGRectGetMaxY(area) - y;
    const double limit = std::max(1., std::min(maxW, maxH * 16/9));
    const double w = std::clamp(initial.size.width + delta, std::min(192.,limit), limit);
    const double h = w*9/16;
    return CGRectMake(left ? x-w : x, bottom ? y-h : y, w,h);
}
// The corner of the area nearest to the rect's center, inset by the margin.
inline CGRect snap(CGRect rect, CGRect area) {
    const bool right = CGRectGetMidX(rect) > CGRectGetMidX(area);
    const bool top = CGRectGetMidY(rect) > CGRectGetMidY(area);
    rect.origin.x = right ? CGRectGetMaxX(area) - margin - rect.size.width : CGRectGetMinX(area) + margin;
    rect.origin.y = top ? CGRectGetMaxY(area) - margin - rect.size.height : CGRectGetMinY(area) + margin;
    return fit(rect, area);
}
// Stack next to another preview that already holds the same corner.
inline CGRect avoid(CGRect rect, CGRect other, CGRect area) {
    if (CGRectIsEmpty(other) || !CGRectIntersectsRect(rect, other)) return rect;
    // Prefer the side toward the screen middle; take the other side if that one does not fit.
    const bool top = CGRectGetMidY(rect) > CGRectGetMidY(area);
    CGRect below = rect, above = rect;
    below.origin.y = CGRectGetMinY(other) - margin - rect.size.height;
    above.origin.y = CGRectGetMaxY(other) + margin;
    below = fit(below, area);
    above = fit(above, area);
    const CGRect first = top ? below : above, second = top ? above : below;
    return CGRectIntersectsRect(first, other) && !CGRectIntersectsRect(second, other) ? second : first;
}
// Damped spring step response (SwiftUI-style response and damping fraction), 0 to 1 with overshoot.
inline double spring(double t, double response = .2, double damping = .6) {
    const double w = 2*M_PI/response, wd = w*std::sqrt(1-damping*damping);
    return 1 - std::exp(-damping*w*t) * (std::cos(wd*t) + damping*w/wd*std::sin(wd*t));
}
inline double easeOut(double t) { return 1 - std::pow(1 - std::clamp(t,0.,1.), 3); }
inline CGRect lerp(CGRect a, CGRect b, double p) {
    return CGRectMake(a.origin.x + (b.origin.x-a.origin.x)*p, a.origin.y + (b.origin.y-a.origin.y)*p,
                      a.size.width + (b.size.width-a.size.width)*p, a.size.height + (b.size.height-a.size.height)*p);
}
inline CGRect scaled(CGRect rect, double s) {
    return CGRectInset(rect, rect.size.width*(1-s)/2, rect.size.height*(1-s)/2);
}
// Keep the nearest corner anchored when switching between the card and icon.
inline CGRect swapSize(CGRect rect, CGSize size, CGRect area) {
    if (CGRectGetMidX(rect) > CGRectGetMidX(area)) rect.origin.x += rect.size.width-size.width;
    if (CGRectGetMidY(rect) > CGRectGetMidY(area)) rect.origin.y += rect.size.height-size.height;
    rect.size = size;
    return fit(rect,area);
}
}
