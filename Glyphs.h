#pragma once
#import <AppKit/AppKit.h>

// Every icon in the app is drawn here, as vectors on an 18 x 18 pt grid: outlines
// use a 1.3 pt stroke, small details a 1 pt stroke, with round caps and joins.
// Add a glyph here before using it anywhere else.
namespace glyph {

enum Kind { Parachute, ParachuteLive, Laptop, Phone, Close, Collapse, Warning, Check, CursorBack, HiddenPreview, Lens };

// Controls that sit on top of video: a dark translucent disc with a white glyph.
constexpr double controlSize = 22;
constexpr double controlFill = .45, controlRim = .16;

inline void draw(Kind kind, NSRect rect) {
    const double s = MIN(rect.size.width, rect.size.height) / 18;
    const NSPoint origin = NSMakePoint(NSMidX(rect) - 9*s, NSMidY(rect) - 9*s);
    auto pt = [&](double x, double y) { return NSMakePoint(origin.x + x*s, origin.y + y*s); };
    auto box = [&](double x, double y, double w, double h) { return NSMakeRect(origin.x + x*s, origin.y + y*s, w*s, h*s); };
    auto line = [&](NSBezierPath *path, double x0, double y0, double x1, double y1) {
        [path moveToPoint:pt(x0, y0)];
        [path lineToPoint:pt(x1, y1)];
    };
    auto stroke = [&](NSBezierPath *path, double width) {
        path.lineWidth = width*s;
        path.lineCapStyle = NSLineCapStyleRound;
        path.lineJoinStyle = NSLineJoinStyleRound;
        [path stroke];
    };

    NSBezierPath *outline = [NSBezierPath bezierPath];
    NSBezierPath *detail = [NSBezierPath bezierPath];
    NSBezierPath *solid = [NSBezierPath bezierPath];
    switch (kind) {
    case Parachute:
    case ParachuteLive: {
        // Canopy with a scalloped hem, four lines and a small payload.
        [outline moveToPoint:pt(2, 10)];
        [outline curveToPoint:pt(16, 10) controlPoint1:pt(2, 17) controlPoint2:pt(16, 17)];
        for (int i = 0; i < 3; ++i) {
            const double x = 16 - 14.0/3*(i+1);
            [outline curveToPoint:pt(x, 10) controlPoint1:pt(x + 14.0/3*.75, 11.4) controlPoint2:pt(x + 14.0/3*.25, 11.4)];
        }
        [outline closePath];
        if (kind == ParachuteLive) [outline fill];
        const double tops[] = {2.4, 6.67, 11.33, 15.6}, ends[] = {7.6, 8.5, 9.5, 10.4};
        for (int i = 0; i < 4; ++i) line(detail, tops[i], 10, ends[i], 5);
        [solid appendBezierPathWithRoundedRect:box(7.25, 1.5, 3.5, 3.5) xRadius:.9*s yRadius:.9*s];
        break;
    }
    case Laptop:
        [outline appendBezierPathWithRoundedRect:box(3.5, 6, 11, 7.5) xRadius:1.2*s yRadius:1.2*s];
        line(outline, 1.75, 4, 16.25, 4);
        break;
    case Phone:
        [outline appendBezierPathWithRoundedRect:box(5.5, 2, 7, 14) xRadius:1.8*s yRadius:1.8*s];
        line(detail, 8.2, 13.9, 9.8, 13.9);
        break;
    case Close:
        line(outline, 5.5, 5.5, 12.5, 12.5);
        line(outline, 12.5, 5.5, 5.5, 12.5);
        break;
    case Collapse:
        line(outline, 5, 9, 13, 9);
        break;
    case Warning:
        [outline moveToPoint:pt(9, 15.5)];
        [outline lineToPoint:pt(16.25, 2.75)];
        [outline lineToPoint:pt(1.75, 2.75)];
        [outline closePath];
        line(outline, 9, 10.5, 9, 7.25);
        [solid appendBezierPathWithOvalInRect:box(8.35, 4.35, 1.3, 1.3)];
        break;
    case Check:
        [outline moveToPoint:pt(4, 9.25)];
        [outline lineToPoint:pt(7.5, 5.75)];
        [outline lineToPoint:pt(14, 12.5)];
        break;
    case CursorBack:
        // An arrow pointer with a small arc turning back.
        [outline moveToPoint:pt(4, 15)];
        [outline lineToPoint:pt(4, 4.5)];
        [outline lineToPoint:pt(6.8, 7.2)];
        [outline lineToPoint:pt(8.6, 3.2)];
        [outline lineToPoint:pt(10.2, 3.9)];
        [outline lineToPoint:pt(8.4, 7.9)];
        [outline lineToPoint:pt(12, 7.9)];
        [outline closePath];
        [detail moveToPoint:pt(12, 13.5)];
        [detail curveToPoint:pt(15.8, 10.5) controlPoint1:pt(14.3, 13.5) controlPoint2:pt(15.8, 12.4)];
        line(detail, 12, 13.5, 13.4, 14.9);
        line(detail, 12, 13.5, 13.4, 12.1);
        break;
    case HiddenPreview:
        [outline moveToPoint:pt(2, 9)];
        [outline curveToPoint:pt(16, 9) controlPoint1:pt(5.5, 13.8) controlPoint2:pt(12.5, 13.8)];
        [outline curveToPoint:pt(2, 9) controlPoint1:pt(12.5, 4.2) controlPoint2:pt(5.5, 4.2)];
        line(outline, 3.5, 3.5, 14.5, 14.5);
        [detail appendBezierPathWithOvalInRect:box(6.8, 6.8, 4.4, 4.4)];
        break;
    case Lens:
        [outline appendBezierPathWithRoundedRect:box(2, 4, 14, 9.5) xRadius:2.2*s yRadius:2.2*s];
        [outline appendBezierPathWithOvalInRect:box(6.2, 5.9, 5.6, 5.6)];
        [detail moveToPoint:pt(6.6, 13.5)];
        [detail lineToPoint:pt(7.5, 15)];
        [detail lineToPoint:pt(10.5, 15)];
        [detail lineToPoint:pt(11.4, 13.5)];
        break;
    }
    stroke(outline, 1.3);
    if (!detail.empty) stroke(detail, 1);
    if (!solid.empty) [solid fill];
}

// A small filled dot, such as a camera's state. Callers set the fill colour.
inline void dot(NSPoint center, double diameter) {
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x - diameter/2, center.y - diameter/2, diameter, diameter)] fill];
}

// A template image: AppKit tints it for light, dark and highlighted backgrounds.
inline NSImage *templateImage(Kind kind, double side, NSString *description) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(side, side) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [NSColor.blackColor set];
        draw(kind, rect);
        return YES;
    }];
    [image setTemplate:YES];
    image.accessibilityDescription = description;
    return image;
}

inline NSImage *controlImage(Kind kind, NSString *description) {
    const double side = controlSize;
    NSImage *image = [NSImage imageWithSize:NSMakeSize(side, side) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor colorWithWhite:0 alpha:controlFill] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:rect] fill];
        [[NSColor colorWithWhite:1 alpha:controlRim] setStroke];
        NSBezierPath *rim = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(rect, .5, .5)];
        rim.lineWidth = 1;
        [rim stroke];
        [NSColor.whiteColor set];
        draw(kind, NSInsetRect(rect, side*.12, side*.12));
        return YES;
    }];
    image.accessibilityDescription = description;
    return image;
}

}
