#import <AppKit/AppKit.h>
#include "DockRaster.hpp"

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

int main(int argc, const char **argv) {
    if (argc!=2) return 2;
    @autoreleasepool {
        auto art=std::make_unique<Atlas>();
        constexpr int width=glyphWidth*5, height=glyphHeight*4;
        auto labels=std::make_unique<Pixel[]>(width*height);
        auto space=CGColorSpaceCreateWithName(kCGColorSpaceExtendedDisplayP3);
        if (!space) return 1;
        bool ok=convert(@"Sky.png",art->sky,side,side,space)
             && convert(@"Canopy.png",art->canopy,side,side,space)
             && convert(@"Clouds.png",art->layers,panoramaWidth,2*skyHeight,space)
             && convert(@"Counts.png",labels.get(),width,height,space);
        CGColorSpaceRelease(space);
        if (!ok) return 1;
        // Store each sharp or blurred glyph in its own contiguous slice.
        for (int i=0;i<20;i++) {
            auto *p=labels.get()+i/5*glyphHeight*width+i%5*glyphWidth;
            for (int y=0;y<glyphHeight;y++)
                memcpy(art->glyphs[i]+y*glyphWidth,p+y*width,glyphWidth*sizeof(Pixel));
        }
        auto bytes=[NSData dataWithBytesNoCopy:art.get() length:sizeof(Atlas) freeWhenDone:NO];
        return [bytes writeToFile:@(argv[1]) atomically:YES] ? 0 : 1;
    }
}
