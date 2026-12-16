#import <signal.h>
#import <errno.h>
#import <AppKit/AppKit.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>

// Sample two synthetic windows only. Never save pixels or window titles.
static long long ms(void) { return (long long)(NSProcessInfo.processInfo.systemUptime * 1000); }
static const int palette[][3] = {
    {224,24,166},{24,190,76},{24,122,232},{245,142,27},
    {120,44,204},{215,39,40},{18,180,189},{164,185,24}
};
@interface Watch : NSObject<SCStreamOutput, SCStreamDelegate>
@property(nonatomic) SCStream *stream;
@property(nonatomic) int index;
@property(nonatomic) int last;
@property(nonatomic) long long lastTime;
@end
@implementation Watch
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    fprintf(stderr,"stopped %d %ld\n",_index,(long)error.code); exit(3);
}
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    if (type!=SCStreamOutputTypeScreen || !CMSampleBufferIsValid(sample)) return;
    NSArray *attachments=(__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample,false);
    if (!attachments.count || [attachments.firstObject[SCStreamFrameInfoStatus] integerValue]!=SCFrameStatusComplete) return;
    CVPixelBufferRef buf=CMSampleBufferGetImageBuffer(sample);
    if (!buf || CVPixelBufferLockBaseAddress(buf,kCVPixelBufferLock_ReadOnly)) return;
    int counts[8]={0}, xsum[8]={0}, ysum[8]={0};
    size_t width=CVPixelBufferGetWidth(buf),height=CVPixelBufferGetHeight(buf),stride=CVPixelBufferGetBytesPerRow(buf);
    const uint8_t *base=CVPixelBufferGetBaseAddress(buf);
    for(int y=height/8; y<height; y+=3) for(int x=0;x<width;x+=3) {
        const uint8_t *p=base+y*stride+x*4;
        if (MAX(p[0],MAX(p[1],p[2]))-MIN(p[0],MIN(p[1],p[2]))<85) continue;
        int distance=8100, nearest=-1;
        for(int i=0;i<8;i++) {
            int dr=p[2]-palette[i][0],dg=p[1]-palette[i][1],db=p[0]-palette[i][2];
            int d=dr*dr+dg*dg+db*db;
            if(d<distance){distance=d; nearest=i;}
        }
        if(nearest>=0){counts[nearest]++;xsum[nearest]+=x;ysum[nearest]+=y;}
    }
    CVPixelBufferUnlockBaseAddress(buf,kCVPixelBufferLock_ReadOnly);
    int best=0;
    for(int i=1;i<8;i++) if(counts[i]>counts[best]) best=i;
    int stage=counts[best]>150 ? best : -1;
    long long now=ms();
    if (stage!=_last || now-_lastTime>=1000) {
        int n=MAX(1,counts[best]);
        printf("%lld %c %d %d %d %d\n",now,_index?'P':'B',stage,counts[best],xsum[best]/n,ysum[best]/n);
        _last=stage; _lastTime=now;
    }
}
@end
int main(int argc,char **argv) {
 @autoreleasepool {
    if(argc!=5 || !CGPreflightScreenCaptureAccess()) return 1;
    setbuf(stdout,NULL);
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [NSApp finishLaunching];
    static NSMutableArray *keepers; keepers=[NSMutableArray array];
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:NO completionHandler:^(SCShareableContent *list,NSError *error) {
        for(int i=0;i<2;i++) {
            SCWindow *target=nil;
            for(SCWindow *w in list.windows) {
                if(w.windowID==atoi(argv[1+2*i]) && w.owningApplication.processID==atoi(argv[2+2*i])
                   && [w.title isEqualToString:i?@"Parachute Video Proxy":@"Parachute Takeover B"]) target=w;
            }
            if(!target) {fprintf(stderr,"missing %d\n",i);exit(2);}
            Watch *watch=[Watch new]; watch.index=i; watch.last=-2; [keepers addObject:watch];
            SCContentFilter *filter=[[SCContentFilter alloc] initWithDesktopIndependentWindow:target];
            SCStreamConfiguration *cfg=[SCStreamConfiguration new];
            cfg.width=target.frame.size.width;cfg.height=target.frame.size.height;
            cfg.colorSpaceName=kCGColorSpaceSRGB;cfg.pixelFormat=kCVPixelFormatType_32BGRA;cfg.showsCursor=NO;
            cfg.ignoreShadowsSingleWindow=YES;cfg.minimumFrameInterval=CMTimeMake(1,20);cfg.queueDepth=3;
            watch.stream=[[SCStream alloc] initWithFilter:filter configuration:cfg delegate:watch];
            if(![watch.stream addStreamOutput:watch type:SCStreamOutputTypeScreen sampleHandlerQueue:dispatch_get_main_queue() error:NULL]) exit(3);
            [watch.stream startCaptureWithCompletionHandler:^(NSError *err){if(err) exit(4);}];
        }
    }];
    [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *timer){
        static int zone=-1;
        NSPoint p=NSEvent.mouseLocation;
        int z=NSPointInRect(p,NSScreen.screens.firstObject.frame)?0:1;
        if(z!=zone){printf("%lld cursor %d\n",ms(),z);zone=z;}
        if(kill(atoi(argv[4]),0)==-1 && errno==ESRCH) exit(0);
    }];
    [NSApp run];
    (void)keepers.count;
 }
}
