#pragma once
#import <CoreGraphics/CoreGraphics.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <iterator>
#include <memory>
#include "DockSky.hpp"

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

// Each uint16_t selects an exact premultiplied P3 color and alpha. A
// packed glyph row retains just the span needed by the bilinear filter.
constexpr int glyphWidth=192, glyphHeight=144;
struct InkRow {
    uint32_t offset; // Logical x=0 in ink. Only sample the packed interval.
    uint8_t first,last; // half-open, in the original 192-pixel coordinate system
};

// Read-only layout shared with Tools/PackDock.mm. Keep the row directory
// together so validating the mapping doesn't fault in every number.
struct Atlas {
    InkRow glyphs[20][glyphHeight];
    SkyRow rows[skyHeight];
    uint16_t first[skyHeight], last[skyHeight];
    int left[side], right[side];
    uint8_t coverage[side][side];
    // Rows equidistant from the tint center share the same weights.
    static constexpr int tintRows=std::max(CountTint::y-inset,side-inset-CountTint::y);
    _Float16 tint[tintRows][skyHeight];
    Pixel colors[1<<16];
    uint16_t sky[side*side], canopy[side*side];
    uint16_t layers[panoramaWidth*skyHeight*2];
    uint16_t ink[1<<18];

    static constexpr Pixel blue{CountTint::red,CountTint::green,CountTint::blue,1};

    // Called only by the asset packer and the synthetic raster tests.
    bool prepare() {
        memset(coverage,0,sizeof(coverage));
        auto ctx=CGBitmapContextCreate(coverage,side,side,8,side,nullptr,kCGImageAlphaOnly);
        if (!ctx) return false;
        auto path=CGPathCreateWithRoundedRect(CGRectMake(inset,inset,skyHeight,skyHeight),55,55,nullptr);
        if (!path) { CGContextRelease(ctx); return false; }
        CGContextAddPath(ctx,path);
        CGContextFillPath(ctx);
        CGPathRelease(path);
        CGContextRelease(ctx);
        for (int y=0;y<side;y++) {
            int l=inset,r=side-inset;
            while (l<r && !coverage[y][l]) l++;
            while (r>l && !coverage[y][r-1]) r--;
            left[y]=l;
            right[y]=r;
        }
        for (int dy=0;dy<tintRows;dy++) {
            double v=(dy+.5)/CountTint::radiusY;
            for (int x=0;x<skyHeight;x++) {
                double u=(x+inset+.5-CountTint::x)/CountTint::radiusX;
                tint[dy][x]=CountTint::opacity(std::sqrt(u*u+v*v));
            }
        }
        constexpr int w=panoramaWidth;
        // Skip the near plane when the visible slice of this row is empty.
        for (int y=0;y<skyHeight;y++) {
            auto row=layers+(skyHeight+y)*w;
            int l=0,r=w;
            while (l<r && !colors[row[l]][3]) l++;
            while (l<r && !colors[row[r-1]][3]) r--;
            rows[y]=SkyRow(y);
            first[y]=l;
            last[y]=r;
        }
        return true;
    }

    static const Atlas *view(const void *bytes, size_t size) {
        if (!bytes || size!=sizeof(Atlas) || reinterpret_cast<uintptr_t>(bytes)%alignof(Atlas)) return nullptr;
        auto *art=static_cast<const Atlas *>(bytes);
        for (const auto &glyph : art->glyphs) for (auto row : glyph) {
            if (row.first>row.last || row.last>glyphWidth ||
                size_t(row.offset)+glyphWidth>std::size(art->ink)) return nullptr;
        }
        for (int y=0;y<side;y++) {
            if (art->left[y]<inset || art->right[y]>side-inset || art->left[y]>art->right[y]) return nullptr;
        }
        // The wrap logic assumes finite sine/cosine coefficients in [-1,1].
        for (int y=0;y<skyHeight;y++) {
            if (art->first[y]>art->last[y] || art->last[y]>panoramaWidth) return nullptr;
            const auto &r=art->rows[y];
            if (!(std::abs(r.s0)<=1 && std::abs(r.c0)<=1 && std::abs(r.s1)<=1 && std::abs(r.c1)<=1))
                return nullptr;
        }
        return art;
    }

    void background(Pixel *dst) const {
        for (int i=0;i<side*side;i++) dst[i]=colors[sky[i]];
    }

    // Contiguous spans stop one pixel short of each wrap so both bilinear
    // samples are in the same row. Keep the common cruising path horizontal.
    template<bool foreground, bool transition>
    void span(Pixel *__restrict__ out,const uint16_t *back,const uint16_t *front,int count,
              _Float16 fx,_Float16 gx,_Float16 gy,_Float16 opacity,
              const _Float16 *weights,_Float16 speed) const {
        using Pair=_Float16 __attribute__((ext_vector_type(8)));
        using Weights=_Float16 __attribute__((ext_vector_type(2)));
        constexpr Pair color=__builtin_shufflevector(blue,blue,0,1,2,3,4,5,6,7);
        auto sample=[&](const uint16_t *p,_Float16 t){
            auto a=colors[p[0]], b=colors[p[1]], c=colors[p[2]];
            Pair ab=__builtin_shufflevector(a,b,0,1,2,3,4,5,6,7);
            Pair bc=__builtin_shufflevector(b,c,0,1,2,3,4,5,6,7);
            return ab+(bc-ab)*t;
        };
        #pragma clang loop unroll_count(8)
        for (int i=0;i<count;i+=2) {
            Pair v=sample(back+i,fx);
            if constexpr (foreground) {
                Pair u=sample(front+i,gx);
                if constexpr (transition) {
                    if (gy) u+=(sample(front+i+panoramaWidth,gx)-u)*gy;
                }
                Pair alpha=__builtin_shufflevector(u,u,3,3,3,3,7,7,7,7);
                v=u+v*((_Float16)1-alpha);
            }
            Weights w;
            memcpy(&w,weights+i,sizeof(w));
            if constexpr (transition) w*=speed;
            v+=(color-v)*__builtin_shufflevector(w,w,0,0,0,0,1,1,1,1);
            if constexpr (transition) {
                Pair base;
                memcpy(&base,out+i,sizeof(base));
                v=base+(v-base)*opacity;
            }
            memcpy(out+i,&v,sizeof(v));
        }
    }

    void skyAt(Pixel *dst,Wind wind) const {
        constexpr int w=panoramaWidth;
        double opacity=wind.opacity();
        Drift drift(wind.phase);
        for (int y=0;y<skyHeight;y++) {
            int row=y+inset, x=left[row], end=right[row];
            double bx=drift.back(rows[y])+x, fx=drift.front(rows[y],y)+x;
            // Both shifts are smaller than the inset. At most one wrap.
            if (bx>=w) bx-=w;
            if (fx>=w) fx-=w;
            double fy=y+wind.lift(y);
            int a=int(bx), b=int(fx), v=int(fy);
            _Float16 dx=bx-a, gx=fx-b, gy=fy-v;
            auto back=layers+y*w, front=layers+(skyHeight+v)*w;
            auto out=dst+row*side;
            const auto *weights=tint[row<CountTint::y ? CountTint::y-1-row : row-CountTint::y];
            while (x<end) {
                int n=std::min({end-x,w-1-a,w-1-b});
                while (n && coverage[row][x+n-1]!=255) n--;
                n-=n%2;
                if (n && coverage[row][x]==255) {
                    const auto *t=weights+(x-inset);
                    if (opacity<1)
                        span<true,true>(out+x,back+a,front+b,n,dx,gx,gy,opacity,t,wind.speed);
                    else if (b<last[y] && b+n>=first[y])
                        span<true,false>(out+x,back+a,front+b,n,dx,gx,0,1,t,1);
                    else
                        span<false,false>(out+x,back+a,front+b,n,dx,gx,0,1,t,1);
                    x+=n; a+=n; b+=n;
                    continue;
                }
                // Antialiased corners, panorama seams and odd tails.
                int next=(b+1)%w;
                auto sample=[&](uint16_t l,uint16_t r,_Float16 t) {
                    Pixel p=colors[l];
                    return p+(colors[r]-p)*t;
                };
                Pixel base=sample(back[a],back[(a+1)%w],dx);
                Pixel cloud=sample(front[b],front[next],gx);
                if (gy) cloud+=(sample(front[b+w],front[next+w],gx)-cloud)*gy;
                Pixel c=cloud+base*(_Float16)(1.f-cloud[3]);
                c+=(blue-c)*(weights[x-inset]*(_Float16)wind.speed);
                Pixel bg=colors[sky[row*side+x]];
                out[x]=bg+(c-bg)*(_Float16)(opacity*coverage[row][x]/255.);
                x++;
                if (++a==w) a=0;
                if (++b==w) b=0;
            }
        }
    }

    // Glyphs have no rotation. Scan just the nontransparent spans, including
    // both contributing rows and the bilinear filter's one-pixel footprint.
    void glyph(Pixel *dst,int index,double y,double scale,double alpha) const {
        const auto &tex=glyphs[index];
        constexpr int w=glyphWidth, h=glyphHeight;
        if (scale==1 && y==0 && alpha==1) {
            for (int row=0;row<h;row++) {
                auto line=tex[row];
                auto p=ink+line.offset+line.first;
                auto out=dst+((side-h)/2+row)*side+(side-w)/2+line.first;
                int x=0,limit=line.last-line.first;
                using Pair=_Float16 __attribute__((ext_vector_type(8)));
                #pragma clang loop unroll_count(4)
                for (;x+1<limit;x+=2) {
                    Pixel l=colors[p[x]], r=colors[p[x+1]];
                    Pair s=__builtin_shufflevector(l,r,0,1,2,3,4,5,6,7), d;
                    memcpy(&d,out+x,sizeof(d));
                    auto a=__builtin_shufflevector(s,s,3,3,3,3,7,7,7,7);
                    auto v=s+d*((_Float16)1-a);
                    memcpy(out+x,&v,sizeof(v));
                }
                if (x<limit) {
                    Pixel s=colors[p[x]];
                    out[x]=s+out[x]*(_Float16)(1.f-s[3]);
                }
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
            auto p=tex[r], q=tex[r+1];
            int l=std::min(p.first,q.first), hEnd=std::max(p.last,q.last);
            if (l>=hEnd) continue;
            // Each row includes the ink of both neighbors plus one filter tap.
            auto upper=ink+p.offset, lower=ink+q.offset;
            int minU=std::max(l-1,0), maxU=std::min(hEnd,w-1);
            int xStart=std::max(left[j],(int)std::floor(leftEdge+(l-1)*scale));
            int xEnd=std::min(right[j],(int)std::ceil(leftEdge+(hEnd+1)*scale));
            float u=(xStart+.5-leftEdge)*step-.5;
            for (int x=xStart;x<xEnd;x++,u+=step) {
                if (u<minU || u>=maxU) continue;
                int i=(int)u;
                _Float16 fx=u-i;
                Pixel a=colors[upper[i]], b=colors[lower[i]];
                a+=(colors[upper[i+1]]-a)*fx;
                b+=(colors[lower[i+1]]-b)*fx;
                Pixel src=(a+(b-a)*fy)*(_Float16)(alpha*coverage[j][x]/255.);
                auto &out=dst[j*side+x];
                out=src+out*(_Float16)(1.f-src[3]);
            }
        }
    }

    // Map destination pixel centers back to a premultiplied texture. The
    // caller supplies the same 512-unit, bottom-up coordinates as AppKit.
    void drawCanopy(Pixel *dst, double cx, double cy, double w, double h,
                    double angle, double opacity) const {
        if (opacity<=0) return;
        double cs=std::cos(angle), sn=std::sin(angle);
        double rx=(std::abs(cs)*w+std::abs(sn)*h)*.25, ry=(std::abs(sn)*w+std::abs(cs)*h)*.25;
        double x0=cx*.5-.5, y0=side-cy*.5-.5;
        int minX=std::max(0,(int)std::floor(x0-rx)), maxX=std::min(side,(int)std::ceil(x0+rx));
        int minY=std::max(0,(int)std::floor(y0-ry)), maxY=std::min(side,(int)std::ceil(y0+ry));
        const float du=cs*side*2/w, dv=sn*side*2/h;
        for (int y=minY;y<maxY;y++) {
            int start=std::max(left[y],minX), end=std::min(right[y],maxX);
            float u=(side-1)*.5+du*(start-x0)-sn*side*2/w*(y-y0);
            float v=(side-1)*.5+dv*(start-x0)+cs*side*2/h*(y-y0);
            for (int x=start;x<end;x++,u+=du,v+=dv) {
                if (u<0 || v<0 || u>=side-1 || v>=side-1) continue;
                int col=(int)u, row=(int)v;
                auto *p=canopy+row*side+col, *q=p+side;
                _Float16 fx=u-col,fy=v-row;
                Pixel a=colors[p[0]], b=colors[q[0]];
                a+=(colors[p[1]]-a)*fx;
                b+=(colors[q[1]]-b)*fx;
                Pixel src=(a+(b-a)*fy)*(_Float16)(opacity*coverage[y][x]/255.);
                Pixel &out=dst[y*side+x];
                out=src+out*(_Float16)(1.f-src[3]);
            }
        }
    }
};
}
#endif
