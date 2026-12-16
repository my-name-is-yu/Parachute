#include "DockRaster.hpp"
#include <cassert>
#include <cstdio>

static void checkMotion() {
    using namespace dock;
    Wind start;
    auto middle=start.advance(launchDuration/2,true);
    assert(middle.speed==.5 && middle.phase>start.phase);
    auto reverse=middle.advance(0,false);
    assert(reverse.speed==middle.speed && reverse.phase==middle.phase);
    auto landing=middle.advance(returnDuration,false);
    assert(landing.speed==0 && landing.phase>middle.phase);
    assert(landing.opacity()==.37 && landing.advance(600,false).phase==landing.phase);
    assert(landing.advance(0,true).phase==landing.phase);
    auto cruise=start.advance(launchDuration,true);
    assert(cruise.opacity()==1 && cruise.speed==1);
    assert(std::abs(cruise.advance(10,true).phase-cruise.phase-10)<1.e-10);
    assert(wrap(-1)==panoramaWidth-1 && wrap(panoramaWidth)==0);
    assert(wrap(-1.e-18)>=0 && wrap(-1.e-18)<panoramaWidth);
}

#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
static void checkSky(dock::Atlas &art,dock::Pixel *dst) {
    using namespace dock;
    constexpr int w=panoramaWidth,h=skyHeight;
    auto data=art.layers;
    for (int y=0;y<h;y++) for (int x=0;x<w;x++) {
        _Float16 a=(x<200 || y%4==0) ? 0 : .75;
        uint16_t back=1+(y%11)*19+x%19, front=a ? 256+(y%5)*7+x%7 : 0;
        art.colors[back]=Pixel{(_Float16)(x%19/19.),(_Float16)(y%11/11.),1,1};
        art.colors[front]=Pixel{a,(_Float16)(a*(x%7)/7.f),(_Float16)(a*(y%5)/5.f),a};
        data[y*w+x]=back;
        data[(h+y)*w+x]=front;
    }
    assert(art.prepare());
    assert(Atlas::view(&art,sizeof(art)));

    // Compare wrapped, fractional samples with a scalar reference. Include
    // zero-coverage pixels, the last atlas row and interrupted transitions.
    for (double phase : {0.,8.25,31.2,59.999,1204.,3600.*24*365}) {
        for (double speed : {0.,.34,.999999999999,1.}) {
            Wind wind{phase,speed};
            art.background(dst);
            art.skyAt(dst,wind);
            for (int y=0;y<h;y++) {
                auto sample=[&](int row,double u) {
                    int k=int(u);
                    auto p=art.layers+w*row;
                    return art.colors[p[k]]+(art.colors[p[(k+1)%w]]-art.colors[p[k]])*(_Float16)(u-k);
                };
                int row=y+inset;
                double sy=y+wind.lift(y);
                for (int x=0;x<side;x++) {
                    double fx=wrap(140-(y<100?22:31)*phase+4*std::sin(phase*.31+y*.033)+x);
                    Pixel back=sample(y,wrap(251-13*phase+2*std::sin(phase*.5+y*.038)+x));
                    Pixel front=sample(h+int(sy),fx);
                    if (int(sy)+1<h) front+=(sample(h+int(sy)+1,fx)-front)*(_Float16)(sy-int(sy));
                    Pixel sky=front+back*(_Float16)(1.f-front[3]);
                    // Reference the selected falloff directly, independent of the mirrored table.
                    double radius=std::hypot((x+.5-128)/116.,(row+.5-136)/105.);
                    double t=std::clamp((1.-radius)/.78,0.,1.);
                    const Pixel blue{.10156,.21289,.67773,1};
                    sky+=(blue-sky)*(_Float16)(.31*t*t*(3-2*t)*speed);
                    Pixel expected=sky*(_Float16)(wind.opacity()*art.coverage[row][x]/255.);
                    for (int i=0;i<4;i++) assert(std::abs((float)(expected[i]-dst[row*side+x][i]))<.002);
                }
            }
        }
    }
}
#endif

int main() {
    checkMotion();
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
    auto art=std::make_unique<dock::Atlas>();
    assert(!dock::Atlas::view(nullptr,sizeof(*art)));
    assert(!dock::Atlas::view(art.get(),sizeof(*art)-1));
    assert(!dock::Atlas::view(reinterpret_cast<char *>(art.get())+1,sizeof(*art)));
    assert(art->prepare());
    assert(dock::Atlas::view(art.get(),sizeof(*art))==art.get());
    auto row=art->rows[1];
    art->rows[1].s0=NAN;
    assert(!dock::Atlas::view(art.get(),sizeof(*art)));
    art->rows[1]=row;
    uint16_t last=art->last[1];
    art->last[1]=dock::panoramaWidth+1;
    assert(!dock::Atlas::view(art.get(),sizeof(*art)));
    art->last[1]=last;
    int l=art->left[100];
    art->left[100]=-1;
    assert(!dock::Atlas::view(art.get(),sizeof(*art)));
    art->left[100]=l;
    auto &line=art->glyphs[19][143];
    for (auto invalid : {dock::InkRow{0,50,49},dock::InkRow{0,0,193},
                         dock::InkRow{UINT32_MAX,1,2},dock::InkRow{1<<18,0,1}}) {
        line=invalid;
        assert(!dock::Atlas::view(art.get(),sizeof(*art)));
    }
    line={(1<<18)-dock::glyphWidth,191,192};
    assert(dock::Atlas::view(art.get(),sizeof(*art)));
    art->colors[65535]=dock::Pixel{1,.5,1,1};
    art->ink[line.offset+191]=65535;
    art->background(dst);
    art->glyph(dst,19,0,1,1);
    int endPixel=(dock::side+dock::glyphHeight)/2*dock::side-(dock::side-dock::glyphWidth)/2-1;
    assert(dst[endPixel-1][3]==0 && dst[endPixel][3]==1 && dst[endPixel+1][3]==0);
    checkSky(*art,dst);

    for (auto &pixel:art->canopy) pixel=65535;
    for (auto &id:art->ink) id=65535;
    for (auto &glyph:art->glyphs) for (int y=0;y<dock::glyphHeight;y++) {
        // Adjacent rows need not cover the same columns.
        glyph[y]= y%4==0 ? dock::InkRow{0,192,192} : dock::InkRow{uint32_t(y*192),21,156};
    }
    art->glyphs[19][72]={0,0,192};
    for (int i=0;i<=500;i++) {
        const double p=i/500.;
        art->glyph(dst,i%20,p*190-95,.77+p*.23,p);
        art->drawCanopy(dst,256+14*std::sin(i),256+p*358,512,512,.054*std::sin(i),1);
    }
    assert(dst[0][3]==0 && dst[255*256+255][3]==0);
    art->glyph(dst,19,0,1,1);
    assert(dst[128*256+128][3]==1);
    CGContextRelease(ctx);
    CGColorSpaceRelease(p3);
    CGColorSpaceRelease(rgb);
    puts("Dock raster and fallback checks passed");
#else
    puts("Dock raster checks skipped on Quartz-only builds");
#endif
}
