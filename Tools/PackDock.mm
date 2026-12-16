#import <AppKit/AppKit.h>
#include "DockRaster.hpp"
#include <unordered_map>

// Build the native tile once. Ship the source PNGs for Quartz as well.
using namespace dock;

static bool convert(NSString *name, Pixel *out, int width, int height, CGColorSpaceRef space) {
    auto source=[[NSImage alloc] initWithContentsOfFile:[@"Assets/" stringByAppendingString:name]];
    auto image=[source CGImageForProposedRect:nullptr context:nil hints:nil];
    if (!image || CGImageGetWidth(image)!=size_t(width) || CGImageGetHeight(image)!=size_t(height)) {
        fprintf(stderr,"Missing or incorrectly sized Dock image %s\n",name.UTF8String);
        return false;
    }
    auto ctx=CGBitmapContextCreate(out,width,height,16,width*sizeof(Pixel),space,format);
    if (!ctx) return false;
    CGContextDrawImage(ctx,CGRectMake(0,0,width,height),image);
    CGContextRelease(ctx);
    return true;
}

// Intern the exact 64-bit representation, never round the components.
struct Palette {
    Atlas &art;
    std::unordered_map<uint64_t,uint32_t> indices;

    bool encode(const Pixel *source, uint16_t *out, size_t count) {
        for (size_t i=0;i<count;i++) {
            uint64_t key;
            static_assert(sizeof(key)==sizeof(Pixel));
            memcpy(&key,source+i,sizeof(key));
            auto [entry,added]=indices.try_emplace(key,indices.size());
            uint32_t index=entry->second;
            if (index>=std::size(art.colors)) {
                fprintf(stderr,"Too many distinct colors in Dock artwork\n");
                return false;
            }
            if (added) art.colors[index]=source[i];
            out[i]=index;
        }
        return true;
    }
};

static bool pack(Atlas &art, CGColorSpaceRef space) {
    Palette palette{art,{}};
    palette.indices.reserve(std::size(art.colors));
    constexpr int width=glyphWidth*5, height=glyphHeight*4;
    auto pixels=std::make_unique<Pixel[]>(width*height);
    auto image=[&](NSString *name,int w,int h,uint16_t *out) {
        if (w*h>width*height) return false;
        memset(pixels.get(),0,w*h*sizeof(Pixel));
        return convert(name,pixels.get(),w,h,space) && palette.encode(pixels.get(),out,w*h);
    };
    if (!image(@"Sky.png",side,side,art.sky) ||
        !image(@"Canopy.png",side,side,art.canopy) ||
        !image(@"Clouds.png",panoramaWidth,2*skyHeight,art.layers)) return false;
    memset(pixels.get(),0,width*height*sizeof(Pixel));
    if (!convert(@"Counts.png",pixels.get(),width,height,space)) return false;

    // Keep each sharp glyph next to its blurred version for the transition.
    uint32_t used=glyphWidth; // Leave room to address the first row from x=0.
    for (int i=0;i<20;i++) {
        int glyph=i/2+10*(i%2);
        auto *base=pixels.get()+glyph/5*glyphHeight*width+glyph%5*glyphWidth;
        auto &rows=art.glyphs[glyph];
        for (int y=0;y<glyphHeight;y++) {
            auto p=base+y*width;
            uint8_t l=0,r=glyphWidth;
            while (l<r && !p[l][3]) l++;
            while (r>l && !p[r-1][3]) r--;
            rows[y]={0,l,r};
        }
        // A moving number interpolates two consecutive rows. Include their
        // union and one transparent sample on either side, so the inner loop
        // needs no bounds checks for each of the four contributing pixels.
        for (int y=0;y<glyphHeight;y++) {
            int l=glyphWidth,r=0;
            for (int j=std::max(0,y-1);j<=std::min(y+1,glyphHeight-1);j++) {
                l=std::min(l,int(rows[j].first));
                r=std::max(r,int(rows[j].last));
            }
            if (l>=r) continue;
            l=std::max(l-1,0);
            r=std::min(r+1,glyphWidth);
            if (used+glyphWidth>std::size(art.ink)) {
                fprintf(stderr,"Dock glyphs exceed ink capacity\n");
                return false;
            }
            rows[y].offset=used-l;
            if (!palette.encode(base+y*width+l,art.ink+used,r-l)) return false;
            used+=r-l;
        }
    }
    return art.prepare();
}

int main(int argc, const char **argv) {
    if (argc!=2) return 2;
    @autoreleasepool {
        auto art=std::make_unique<Atlas>();
        auto space=CGColorSpaceCreateWithName(kCGColorSpaceExtendedDisplayP3);
        if (!space) return 1;
        bool ok=pack(*art,space);
        CGColorSpaceRelease(space);
        if (!ok || !Atlas::view(art.get(),sizeof(Atlas))) return 1;
        auto bytes=[NSData dataWithBytesNoCopy:art.get() length:sizeof(Atlas) freeWhenDone:NO];
        return [bytes writeToFile:@(argv[1]) atomically:YES] ? 0 : 1;
    }
}
