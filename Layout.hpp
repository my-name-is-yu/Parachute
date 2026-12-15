#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <algorithm>
#include <cmath>

namespace layout {
constexpr double iconSize = 48;
constexpr double margin = 12, pileOffset = 8;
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
// Stack next to another preview that already holds the same corner: above or
// below, or beside it when neither fits on screen.
inline CGRect avoid(CGRect rect, CGRect other, CGRect area) {
    if (CGRectIsEmpty(other) || !CGRectIntersectsRect(rect, other)) return rect;
    // Prefer the side toward the screen middle; take another side if that one does not fit.
    const double gap = margin;
    const bool top = CGRectGetMidY(rect) > CGRectGetMidY(area);
    const bool right = CGRectGetMidX(rect) > CGRectGetMidX(area);
    CGRect inward = rect, outward = rect, beside = rect;
    inward.origin.y = top ? CGRectGetMinY(other) - gap - rect.size.height : CGRectGetMaxY(other) + gap;
    outward.origin.y = top ? CGRectGetMaxY(other) + gap : CGRectGetMinY(other) - gap - rect.size.height;
    beside.origin.x = right ? CGRectGetMinX(other) - gap - rect.size.width : CGRectGetMaxX(other) + gap;
    const CGRect order[] = {fit(inward, area), fit(outward, area), fit(beside, area)};
    for (const CGRect &c : order)
        if (!CGRectIntersectsRect(c, other)) return c;
    return order[0];
}
// Generous, size-relative corners for a card (drawn with the continuous corner curve).
inline double cornerRadius(double height) { return std::clamp(height*.12, 16., 30.); }
// Icons gather in one pile: the one behind peeks out a little toward the screen middle.
inline CGRect behind(CGRect front, CGRect area) {
    const bool top = CGRectGetMidY(front) > CGRectGetMidY(area);
    return fit(CGRectOffset(front, 0, top ? -pileOffset : pileOffset), area);
}
// Where a thrown preview would come to rest, using the scroll view deceleration
// rate. A throw that is mostly along one axis ignores the other axis, so a
// sideways flick does not also flip the preview to the opposite edge.
inline CGPoint projection(CGPoint velocity) {
    constexpr double rate = .998, scale = rate / (1 - rate) / 1000;
    const double x = std::fabs(velocity.x), y = std::fabs(velocity.y);
    if (x > 2.5*y) velocity.y = 0;
    else if (y > 2.5*x) velocity.x = 0;
    return CGPointMake(velocity.x*scale, velocity.y*scale);
}
// A gesture counts as meant along an axis once it is either fast or long enough,
// so a short deliberate swipe still sends a preview to the next corner.
constexpr double intentSpeed = 400, intentDistance = 40;
// -1, 0 or 1 for each axis: the side a gesture points to, if it clearly points to one.
inline CGPoint intent(CGPoint velocity, CGPoint moved) {
    auto axis = [](double v, double d) {
        if (std::fabs(v) >= intentSpeed) return v < 0 ? -1. : 1.;
        if (std::fabs(d) >= intentDistance) return d < 0 ? -1. : 1.;
        return 0.;
    };
    CGPoint side = CGPointMake(axis(velocity.x, moved.x), axis(velocity.y, moved.y));
    // When one axis clearly dominates, drift on the other does not count.
    const double sx = std::max(std::fabs(velocity.x)/intentSpeed, std::fabs(moved.x)/intentDistance);
    const double sy = std::max(std::fabs(velocity.y)/intentSpeed, std::fabs(moved.y)/intentDistance);
    if (sx > 2.5*sy) side.y = 0;
    else if (sy > 2.5*sx) side.x = 0;
    return side;
}
// The corner a preview released with this velocity, after moving this far, should
// settle into: toward the side the gesture points to, or else the nearest one.
inline CGRect aim(CGRect rect, CGPoint velocity, CGRect area, CGPoint moved = CGPointZero) {
    const CGPoint p = projection(velocity), side = intent(velocity, moved);
    CGRect to = snap(CGRectOffset(rect, p.x, p.y), area);
    if (side.x) to.origin.x = side.x > 0 ? CGRectGetMaxX(area) - margin - rect.size.width : CGRectGetMinX(area) + margin;
    if (side.y) to.origin.y = side.y > 0 ? CGRectGetMaxY(area) - margin - rect.size.height : CGRectGetMinY(area) + margin;
    return fit(to, area);
}
// While moving, a card may be pushed past the left or right edge with resistance,
// up to half its width, so it can be tucked away as an icon.
inline CGRect fitLoose(CGRect rect, CGRect area) {
    const double w = rect.size.width, minX = CGRectGetMinX(area), maxX = CGRectGetMaxX(area) - w;
    double x = rect.origin.x;
    if (x < minX) x = minX - std::min(w/2, (minX - x)/2);
    else if (x > maxX) x = maxX + std::min(w/2, (x - maxX)/2);
    rect = fit(rect, area);
    rect.origin.x = x;
    return rect;
}
// -1 or 1 when a card released past the left or right edge should collapse to an
// icon on that side: it is already past the edge and would end up a third off.
inline int tuck(CGRect rect, CGPoint velocity, CGRect area) {
    const double w = rect.size.width;
    const double x = rect.origin.x + projection(velocity).x;
    if (CGRectGetMinX(rect) < CGRectGetMinX(area) && x < CGRectGetMinX(area) - w/3) return -1;
    if (CGRectGetMaxX(rect) > CGRectGetMaxX(area) && x + w > CGRectGetMaxX(area) + w/3) return 1;
    return 0;
}
// An icon released toward the middle of the screen, rather than toward a corner,
// is pulled back out into a card.
inline bool pulledOut(CGRect icon, CGPoint velocity, CGRect area) {
    const double x = CGRectGetMidX(icon) + projection(velocity).x;
    const double quarter = CGRectGetWidth(area)/4;
    return x > CGRectGetMinX(area) + quarter && x < CGRectGetMaxX(area) - quarter;
}
// The nearer of the small and large widths, compared by ratio.
inline double detent(double width) {
    return std::log(width/smallWidth) < std::log(largeWidth/width) ? smallWidth : largeWidth;
}
// Damped spring step response (SwiftUI-style response and damping fraction), 0 to 1.
// v0 is the starting speed as a fraction of the distance per second, so a throw
// carries straight into the settle instead of starting from rest.
// Nearly critically damped, so a preview glides into place without bouncing.
inline double spring(double t, double v0 = 0, double response = .3, double damping = .92) {
    const double w = 2*M_PI/response, wd = w*std::sqrt(1-damping*damping);
    return 1 - std::exp(-damping*w*t) * (std::cos(wd*t) + (damping*w - v0)/wd*std::sin(wd*t));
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
