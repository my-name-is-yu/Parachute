#import "Glyphs.h"
#import "Preview.h"
#import <QuartzCore/QuartzCore.h>

// The camera-off screen. On a virtual display this is what the other side of a
// screen share sees, so it shows only the camera name and whether it is off or
// starting. Both lines live in their own layers and switch by opacity alone, so
// the change never flashes through an empty frame.
static const double fadeIn = .15, fadeOut = .2;

@implementation CameraView {
    CALayer *mark, *markShape;
    CATextLayer *offLabel, *startingLabel;
}

// The shared display always uses the dark appearance, whatever the Mac uses.
- (CGColorRef)resolve:(NSColor *)color {
    __block CGColorRef cg = nil;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{ cg = color.CGColor; }];
    return cg;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.wantsLayer = YES;
    // The parachute glyph masks a solid layer, so its colour can crossfade.
    mark = [CALayer layer];
    markShape = [CALayer layer];
    mark.mask = markShape;
    [self.layer addSublayer:mark];
    offLabel = [CATextLayer layer];
    startingLabel = [CATextLayer layer];
    startingLabel.opacity = 0;
    for (CATextLayer *label in @[offLabel, startingLabel]) {
        label.alignmentMode = kCAAlignmentCenter;
        label.truncationMode = kCATruncationEnd;
        [self.layer addSublayer:label];
    }
    [self layoutPlaceholder];
    return self;
}

- (void)setSourceName:(NSString *)name {
    _sourceName = [name copy];
    [self layoutPlaceholder];
}

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self layoutPlaceholder];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self layoutPlaceholder];
}

- (NSAttributedString *)text:(NSString *)string size:(double)size {
    NSColor *color = [NSColor colorWithCGColor:[self resolve:NSColor.secondaryLabelColor]];
    return [[NSAttributedString alloc] initWithString:string attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:size],
        NSForegroundColorAttributeName: color}];
}

- (BOOL)starting { return _state == CameraState::Starting; }

// Gray while off, the starting colour while starting.
- (void)tintMark {
    mark.backgroundColor = [self resolve:self.starting ? cameraStateColor(CameraState::Starting)
                                                       : NSColor.secondaryLabelColor];
}

// Sizes follow the view so the 1280 x 720 display and the small preview match.
// Text stays readable when a meeting app shows the share scaled down.
- (void)layoutPlaceholder {
    if (!mark) return;
    NSRect b = self.bounds;
    double unit = NSWidth(b) / 1280, scale = self.window.backingScaleFactor ?: 1;
    double size = MAX(64 * unit, 24), fontSize = MAX(28 * unit, 11), gap = MAX(20 * unit, 8);
    double lineHeight = ceil(fontSize * 1.3);
    double top = NSMidY(b) + (size + gap + lineHeight) / 2;
    NSString *name = self.sourceName.length ? [self.sourceName stringByAppendingString:@" camera"] : @"Camera";
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.layer.backgroundColor = [self resolve:NSColor.windowBackgroundColor];
    mark.frame = CGRectMake(NSMidX(b) - size / 2, top - size, size, size);
    markShape.frame = mark.bounds;
    markShape.contentsScale = scale;
    markShape.contents = [glyph::templateImage(glyph::Parachute, size, nil) layerContentsForContentsScale:scale];
    [self tintMark];
    offLabel.string = [self text:[name stringByAppendingString:@" is off"] size:fontSize];
    startingLabel.string = [self text:[name stringByAppendingString:@" is starting…"] size:fontSize];
    for (CATextLayer *label in @[offLabel, startingLabel]) {
        label.contentsScale = scale;
        label.frame = CGRectMake(NSMinX(b) + 8, top - size - gap - lineHeight, NSWidth(b) - 16, lineHeight);
    }
    [CATransaction commit];
}

- (void)setState:(CameraState)state {
    if (state == _state) return;
    BOOL wasStarting = self.starting;
    _state = state;
    // Live video covers this view, so it keeps the starting line underneath.
    BOOL showStarting = self.starting || state == CameraState::Live;
    if (state == CameraState::Live) return;
    CAMediaTimingFunction *ease = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [CATransaction begin];
    [CATransaction setAnimationTimingFunction:ease];
    [CATransaction setAnimationDuration:fadeIn];
    (showStarting ? startingLabel : offLabel).opacity = 1;
    [self tintMark];
    [CATransaction commit];
    [CATransaction begin];
    [CATransaction setAnimationTimingFunction:ease];
    [CATransaction setAnimationDuration:fadeOut];
    (showStarting ? offLabel : startingLabel).opacity = 0;
    [CATransaction commit];
    if (self.starting && !wasStarting && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)
        [self open];
}

// The canopy opens once as the camera starts. Damped so it does not bounce.
- (void)open {
    CASpringAnimation *open = [CASpringAnimation animationWithKeyPath:@"transform"];
    open.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(.4, .85, 1)];
    open.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    // Response 0.3 s, damping ratio 0.92.
    open.mass = 1;
    open.stiffness = pow(2 * M_PI / .3, 2);
    open.damping = 4 * M_PI * .92 / .3;
    open.duration = open.settlingDuration;
    [mark addAnimation:open forKey:@"open"];
}
@end
