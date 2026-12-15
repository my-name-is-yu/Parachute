#pragma once
#import <AppKit/AppKit.h>

// Interface glyphs drawn as vectors so they scale cleanly and match the menu bar icon.
// Each glyph is laid out on an 18 x 18 pt grid: outlines use a 1.3 pt stroke, small
// details a 1 pt stroke, with round caps and joins. Callers set the colour.
namespace glyph {

enum Kind { Laptop, Phone, Close, Collapse };

inline void draw(Kind kind, NSRect rect) {
    const double s = MIN(rect.size.width, rect.size.height) / 18;
    const NSPoint origin = NSMakePoint(NSMidX(rect) - 9*s, NSMidY(rect) - 9*s);
    auto pt = [&](double x, double y) { return NSMakePoint(origin.x + x*s, origin.y + y*s); };
    auto box = [&](double x, double y, double w, double h) { return NSMakeRect(origin.x + x*s, origin.y + y*s, w*s, h*s); };
    auto stroke = [&](NSBezierPath *path, double width) {
        path.lineWidth = width*s;
        path.lineCapStyle = NSLineCapStyleRound;
        path.lineJoinStyle = NSLineJoinStyleRound;
        [path stroke];
    };

    NSBezierPath *outline = [NSBezierPath bezierPath];
    NSBezierPath *detail = [NSBezierPath bezierPath];
    switch (kind) {
    case Laptop:
        [outline appendBezierPathWithRoundedRect:box(3.5, 6, 11, 7.5) xRadius:1.2*s yRadius:1.2*s];
        [outline moveToPoint:pt(1.75, 4)];
        [outline lineToPoint:pt(16.25, 4)];
        break;
    case Phone:
        [outline appendBezierPathWithRoundedRect:box(5.5, 2, 7, 14) xRadius:1.8*s yRadius:1.8*s];
        [detail moveToPoint:pt(8.2, 13.9)];
        [detail lineToPoint:pt(9.8, 13.9)];
        break;
    case Close:
        [outline moveToPoint:pt(5.5, 5.5)];
        [outline lineToPoint:pt(12.5, 12.5)];
        [outline moveToPoint:pt(12.5, 5.5)];
        [outline lineToPoint:pt(5.5, 12.5)];
        break;
    case Collapse:
        [outline moveToPoint:pt(5, 9)];
        [outline lineToPoint:pt(13, 9)];
        break;
    }
    stroke(outline, 1.3);
    if (!detail.empty) stroke(detail, 1);
}

// A round control for use on top of video: a dark translucent disc with a light glyph.
inline NSImage *controlImage(Kind kind, double side, NSString *description) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(side, side) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor colorWithWhite:0 alpha:.55] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:rect] fill];
        [[NSColor colorWithWhite:1 alpha:.18] setStroke];
        NSBezierPath *rim = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(rect, .5, .5)];
        rim.lineWidth = 1;
        [rim stroke];
        [NSColor.whiteColor setStroke];
        draw(kind, NSInsetRect(rect, side*.12, side*.12));
        return YES;
    }];
    image.accessibilityDescription = description;
    return image;
}

}
