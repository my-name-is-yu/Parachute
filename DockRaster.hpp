#pragma once
#import <CoreGraphics/CoreGraphics.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>

#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
namespace dock {
// Native Retina Dock surface. All other targets keep the Quartz renderer.
constexpr int side = 256;
constexpr auto format = kCGBitmapByteOrder16Little | kCGBitmapFloatComponents | kCGImageAlphaPremultipliedLast;
using Pixel = _Float16 __attribute__((ext_vector_type(4)));

inline Pixel *surface(CGContextRef ctx, CGRect bounds) {
    auto m = CGContextGetCTM(ctx);
    if (m.b || m.c || m.tx || m.ty || m.a<=0 || m.d<=0 ||
        !CGRectEqualToRect(CGContextConvertRectToDeviceSpace(ctx,bounds),CGRectMake(0,0,side,side)) ||
        !CGRectEqualToRect(CGContextGetClipBoundingBox(ctx),bounds) ||
        CGBitmapContextGetWidth(ctx)!=side || CGBitmapContextGetHeight(ctx)!=side ||
        CGBitmapContextGetBytesPerRow(ctx)!=side*sizeof(Pixel) ||
        CGBitmapContextGetBitsPerComponent(ctx)!=16 || CGBitmapContextGetBitmapInfo(ctx)!=format) return nullptr;
    auto space = CGBitmapContextGetColorSpace(ctx);
    auto name = space ? CGColorSpaceGetName(space) : nullptr;
    if (!name || !CFEqual(name,kCGColorSpaceExtendedDisplayP3)) return nullptr;
    auto *data = CGBitmapContextGetData(ctx);
    return reinterpret_cast<uintptr_t>(data)%alignof(Pixel) ? nullptr : static_cast<Pixel *>(data);
}

// Convert the original assets once, in the destination color space.
struct Texture {
    std::unique_ptr<Pixel[]> pixels;
    int width = 0, height = 0;
    int first[side] = {}, last[side] = {};
    bool load(CGImageRef image, CGColorSpaceRef space) {
        if (pixels) return true;
        if (!image) return false;
        width = (int)CGImageGetWidth(image);
        height = (int)CGImageGetHeight(image);
        if (width<2 || height<2 || width>side || height>side) return false;
        auto data = std::unique_ptr<Pixel[]>(new(std::nothrow) Pixel[width*height]());
        if (!data) return false;
        auto ctx = CGBitmapContextCreate(data.get(),width,height,16,width*sizeof(Pixel),space,format);
        if (!ctx) return false;
        CGContextDrawImage(ctx,CGRectMake(0,0,width,height),image);
        CGContextRelease(ctx);
        pixels = std::move(data);
        for (int y=0;y<height;y++) {
            const Pixel *p = pixels.get()+width*y;
            int l=0, r=width;
            while (l<r && !p[l][3]) l++;
            while (r>l && !p[r-1][3]) r--;
            first[y]=l;
            last[y]=r;
        }
        return true;
    }
};

// Scale and rotate each cloud once. Keep the fractional position for the
// final blend so slow motion doesn't jump from pixel to pixel.
struct Cloud {
    Texture image;
    bool prepare(CGImageRef asset, CGColorSpaceRef space, double w, double angle) {
        if (image.pixels) return true;
        if (!asset) return false;
        // Bounding box of the rotated sprite, plus a transparent filter border.
        double c=std::abs(std::cos(angle)), s=std::abs(std::sin(angle));
        int width=std::ceil(w*.5*(c+.61*s))+4, height=std::ceil(w*.5*(s+.61*c))+4;
        if (width>side || height>side) return false;
        auto data = std::unique_ptr<Pixel[]>(new(std::nothrow) Pixel[width*height]());
        if (!data) return false;
        auto ctx = CGBitmapContextCreate(data.get(),width,height,16,width*sizeof(Pixel),space,format);
        if (!ctx) return false;
        CGContextTranslateCTM(ctx,width*.5,height*.5);
        CGContextRotateCTM(ctx,angle);
        CGContextDrawImage(ctx,CGRectMake(-w*.25,-w*.1525,w*.5,w*.305),asset);
        CGContextRelease(ctx);
        image.width = width;
        image.height = height;
        image.pixels = std::move(data);
        for (int y=1;y<height;y++) {
            auto row = image.pixels.get()+y*width;
            auto empty = [&](int x) { return row[x][3]==0 && row[x-width][3]==0; };
            int l=1,r=width-1;
            while (l<r && empty(l)) l++;
            while (r>l && empty(r)) r--;
            image.first[y]=l;
            image.last[y]=std::min(width,r+2);
        }
        return true;
    }
};

struct Raster {
    Texture sky, canopy, digits[20];
    Cloud clouds[30];
    uint8_t coverage[side][side] = {};
    int left[side], right[side];

    bool prepare(CGImageRef image, CGColorSpaceRef space) {
        if (sky.pixels) return true;
        if (!image || CGImageGetWidth(image)!=side || CGImageGetHeight(image)!=side) return false;
        auto ctx = CGBitmapContextCreate(coverage,side,side,8,side,nullptr,kCGImageAlphaOnly);
        if (!ctx) return false;
        auto path = CGPathCreateWithRoundedRect(CGRectMake(25,25,206,206),55,55,nullptr);
        if (!path) { CGContextRelease(ctx); return false; }
        CGContextAddPath(ctx,path);
        CGContextFillPath(ctx);
        CGPathRelease(path);
        CGContextRelease(ctx);
        for (int y=0;y<side;y++) {
            int l=0,r=side;
            while (l<r && !coverage[y][l]) l++;
            while (r>l && !coverage[y][r-1]) r--;
            left[y]=l;
            right[y]=r;
        }
        return sky.load(image,space);
    }

    void stamp(Pixel *dst, const Cloud &cloud, double cx, double cy, double opacity) const {
        const Texture &tex=cloud.image;
        double x=(cx-tex.width)*.5, y=side-(cy+tex.height)*.5;
        int x0=std::floor(x), y0=std::floor(y);
        _Float16 fx=x-x0, fy=y-y0;
        for (int r=std::max(1,-y0);r<std::min(tex.height,side-y0);r++) {
            int row=y0+r;
            int end=std::min(tex.last[r],right[row]-x0);
            auto p=tex.pixels.get()+r*tex.width, q=p-tex.width;
            for (int j=std::max(tex.first[r],left[row]-x0);j<end;j++) {
                Pixel *out=dst+row*side+(x0+j);
                auto mask=coverage[row]+(x0+j);
                if (j+1<end && mask[0]==255 && mask[1]==255) {
                    using Pair=_Float16 __attribute__((ext_vector_type(8)));
                    auto load=[](const Pixel *ptr) { Pair v; memcpy(&v,ptr,sizeof(v)); return v; };
                    Pair a=load(p+j), b=load(q+j);
                    a+=(load(p+j-1)-a)*fx;
                    b+=(load(q+j-1)-b)*fx;
                    Pair src=(a+(b-a)*fy)*(_Float16)opacity;
                    Pair alpha=__builtin_shufflevector(src,src,3,3,3,3,7,7,7,7);
                    Pair result=src+load(out)*((_Float16)1-alpha);
                    memcpy(out,&result,sizeof(result));
                    j++;
                } else {
                    Pixel a=p[j]+(p[j-1]-p[j])*fx, b=q[j]+(q[j-1]-q[j])*fx;
                    Pixel src=(a+(b-a)*fy)*(_Float16)(opacity*mask[0]/255.);
                    *out=src+*out*(_Float16)(1.f-src[3]);
                }
            }
        }
    }

    // Glyphs have no rotation. Scan just the nontransparent spans, including
    // both contributing rows and the bilinear filter's one-pixel footprint.
    void glyph(Pixel *dst,const Texture &tex,double y,double scale,double alpha) const {
        int w=tex.width, h=tex.height;
        if (scale==1 && y==0 && alpha==1) {
            for (int row=0;row<h;row++) {
                auto p=tex.pixels.get()+w*row;
                auto out=dst+((side-h)/2+row)*side+(side-w)/2;
                for (int x=tex.first[row];x<tex.last[row];x++)
                    out[x]=p[x]+out[x]*(_Float16)(1.f-p[x][3]);
            }
            return;
        }
        double top=(side-y-h*scale)*.5, leftEdge=(side-w*scale)*.5;
        int start=std::max(0,(int)std::floor(top)), end=std::min(side,(int)std::ceil(top+h*scale));
        float step=1/scale;
        for (int j=start;j<end;j++) {
            float v=(j+.5-top)*step-.5;
            if (v<0 || v>=h-1) continue;
            int r=(int)v;
            _Float16 fy=v-r;
            auto p=tex.pixels.get()+w*r, q=p+w;
            int l=std::min(tex.first[r],tex.first[r+1]), hEnd=std::max(tex.last[r],tex.last[r+1]);
            int xStart=std::max(left[j],(int)std::floor(leftEdge+(l-1)*scale));
            int xEnd=std::min(right[j],(int)std::ceil(leftEdge+(hEnd+1)*scale));
            float u=(xStart+.5-leftEdge)*step-.5;
            for (int x=xStart;x<xEnd;x++,u+=step) {
                if (u<0 || u>=w-1) continue;
                int i=(int)u;
                _Float16 fx=u-i;
                Pixel a=p[i]+(p[i+1]-p[i])*fx, b=q[i]+(q[i+1]-q[i])*fx;
                Pixel src=(a+(b-a)*fy)*(_Float16)(alpha*coverage[j][x]/255.);
                auto &out=dst[j*side+x];
                out=src+out*(_Float16)(1.f-src[3]);
            }
        }
    }

    // Map destination pixel centers back to a premultiplied texture. The
    // caller supplies the same 512-unit, bottom-up coordinates as AppKit.
    void blend(Pixel *dst, const Texture &tex, double cx, double cy, double w, double h,
               double angle, double opacity) const {
        if (opacity<=0) return;
        double cs=std::cos(angle), sn=std::sin(angle);
        double rx=(std::abs(cs)*w+std::abs(sn)*h)*.25, ry=(std::abs(sn)*w+std::abs(cs)*h)*.25;
        double x0=cx*.5-.5, y0=side-cy*.5-.5;
        int minX=std::max(0,(int)std::floor(x0-rx)), maxX=std::min(side,(int)std::ceil(x0+rx));
        int minY=std::max(0,(int)std::floor(y0-ry)), maxY=std::min(side,(int)std::ceil(y0+ry));
        const float du=cs*tex.width*2/w, dv=sn*tex.height*2/h;
        for (int y=minY;y<maxY;y++) {
            int start=std::max(left[y],minX), end=std::min(right[y],maxX);
            float u=(tex.width-1)*.5+du*(start-x0)-sn*tex.width*2/w*(y-y0);
            float v=(tex.height-1)*.5+dv*(start-x0)+cs*tex.height*2/h*(y-y0);
            for (int x=start;x<end;x++,u+=du,v+=dv) {
                if (u<0 || v<0 || u>=tex.width-1 || v>=tex.height-1) continue;
                int col=(int)u, row=(int)v;
                const Pixel *p=tex.pixels.get()+row*tex.width+col, *q=p+tex.width;
                _Float16 fx=u-col,fy=v-row;
                Pixel a=p[0]+(p[1]-p[0])*fx, b=q[0]+(q[1]-q[0])*fx;
                Pixel src=(a+(b-a)*fy)*(_Float16)(opacity*coverage[y][x]/255.);
                Pixel &out=dst[y*side+x];
                out=src+out*(_Float16)(1.f-src[3]);
            }
        }
    }
};
}
#endif
