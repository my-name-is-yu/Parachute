#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <algorithm>
#include <cmath>

namespace layout {
constexpr double iconSize = 48;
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
// Keep the nearest corner anchored when switching between the card and icon.
inline CGRect swapSize(CGRect rect, CGSize size, CGRect area) {
    if (CGRectGetMidX(rect) > CGRectGetMidX(area)) rect.origin.x += rect.size.width-size.width;
    if (CGRectGetMidY(rect) > CGRectGetMidY(area)) rect.origin.y += rect.size.height-size.height;
    rect.size = size;
    return fit(rect,area);
}
}
