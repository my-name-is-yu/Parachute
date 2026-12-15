#import <Carbon/Carbon.h>
#import <Foundation/Foundation.h>

static TISInputSourceRef Source(NSString *name) {
    NSDictionary *filter = @{(__bridge NSString *)kTISPropertyInputSourceID:name};
    NSArray *sources=CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)filter,true));
    return sources.count ? (__bridge_retained TISInputSourceRef)sources.firstObject : NULL;
}

static BOOL Enabled(TISInputSourceRef source) {
    return source && TISGetInputSourceProperty(source,kTISPropertyInputSourceIsEnabled)==kCFBooleanTrue;
}

int main(int argc,const char **argv) {
    @autoreleasepool {
        NSString *parentID=@"com.apple.inputmethod.Kotoeri.RomajiTyping";
        TISInputSourceRef parent=Source(parentID), palette=Source(@"com.apple.50onPaletteIM");
        if (!parent || !palette || argc<2) return 2;
        NSString *mode=@(argv[1]);
        OSStatus status=0;
        if ([mode isEqual:@"japanese"]) {
            if (!Enabled(parent)) status=TISEnableInputSource(parent);
            TISInputSourceRef hira=Source([parentID stringByAppendingString:@".Japanese"]);
            if (!status) status=hira ? TISSelectInputSource(hira) : paramErr;
            if (hira) CFRelease(hira);
        } else if ([mode isEqual:@"restore"] && argc==5) {
            TISInputSourceRef original=Source(@(argv[2]));
            status=original ? TISSelectInputSource(original) : paramErr;
            if (!status && Enabled(parent) && !atoi(argv[3])) status=TISDisableInputSource(parent);
            if (!status && Enabled(palette) && !atoi(argv[4])) status=TISDisableInputSource(palette);
            if (original) CFRelease(original);
        } else if (![mode isEqual:@"state"]) {
            return 2;
        }
        TISInputSourceRef active=TISCopyCurrentKeyboardInputSource();
        CFStringRef current=TISGetInputSourceProperty(active,kTISPropertyInputSourceID);
        NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"current": (__bridge NSString *)current ?: @"",
            @"parent": @(Enabled(parent)), @"palette": @(Enabled(palette)), @"status": @(status)} options:0 error:NULL];
        fwrite(data.bytes,1,data.length,stdout);
        puts("");
        CFRelease(active);
        CFRelease(parent);
        CFRelease(palette);
        return status != 0;
    }
}
