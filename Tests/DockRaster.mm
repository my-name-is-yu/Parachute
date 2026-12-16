#include "DockRaster.hpp"
#include <cassert>
#include <cstdio>

int main() {
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    const auto bounds = CGRectMake(0,0,256,256);
    auto p3 = CGColorSpaceCreateWithName(kCGColorSpaceExtendedDisplayP3);
    auto rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(nullptr,256,256,16,2048,p3,dock::format);
    assert(ctx);
    auto dst = dock::surface(ctx,bounds);
    assert(dst);

    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx,CGRectMake(0,0,128,128));
    assert(!dock::surface(ctx,bounds));
    CGContextRestoreGState(ctx);
    CGContextSaveGState(ctx);
    CGContextScaleCTM(ctx,-1,1);
    assert(!dock::surface(ctx,bounds));
    CGContextRestoreGState(ctx);
    auto checkFallback = [&](CGContextRef other) {
        assert(other && !dock::surface(other,bounds));
        CGContextRelease(other);
    };
    checkFallback(CGBitmapContextCreate(nullptr,256,256,8,1024,rgb,kCGImageAlphaPremultipliedLast));
    checkFallback(CGBitmapContextCreate(nullptr,256,256,16,2048,rgb,dock::format));
    checkFallback(CGBitmapContextCreate(nullptr,128,128,16,1024,p3,dock::format));

    // Cover both filter edges, the rounded clip and the two-pixel SIMD loop.
    dock::Raster raster;
    assert(!raster.prepare(nullptr,p3));
    auto sky = CGBitmapContextCreateImage(ctx);
    assert(raster.prepare(sky,p3));
    CGImageRelease(sky);
    auto tex = CGBitmapContextCreate(nullptr,192,144,16,0,p3,dock::format);
    CGContextSetRGBFillColor(tex,1,.5,1,1);
    CGContextFillRect(tex,CGRectMake(0,0,192,144));
    auto pic = CGBitmapContextCreateImage(tex);
    assert(raster.digits[0].load(pic,p3));
    assert(raster.canopy.load(pic,p3));
    assert(raster.clouds[0].prepare(pic,p3,187,.23));
    CGImageRelease(pic);
    CGContextRelease(tex);

    for (int i=0;i<=500;i++) {
        const double p=i/500.;
        raster.glyph(dst,raster.digits[0],p*190-95,.77+p*.23,p);
        raster.stamp(dst,raster.clouds[0],p*800-144,256+300*std::sin(i),p);
        raster.blend(dst,raster.canopy,256+14*std::sin(i),256+p*358,512,512,.054*std::sin(i),1);
    }
    assert(dst[0][3]==0 && dst[255*256+255][3]==0);
    raster.glyph(dst,raster.digits[0],0,1,1);
    assert(dst[128*256+128][3]==1);
    CGContextRelease(ctx);
    CGColorSpaceRelease(p3);
    CGColorSpaceRelease(rgb);
    puts("Dock raster and fallback checks passed");
#else
    puts("Dock raster checks skipped on Quartz-only builds");
#endif
}
