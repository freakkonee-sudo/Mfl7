// MFL7Skip.m - floating "Skip" button: force-skips the current video.
// Works at AVFoundation / WKWebView level, so it does not depend on Rave's Swift internals.
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

static NSHashTable<AVPlayer *> *gPlayers;
static __weak AVPlayer *gLastPlayer;

static void MFL7Track(AVPlayer *p) {
    if (!p) return;
    @synchronized (gPlayers) { [gPlayers addObject:p]; }
    gLastPlayer = p;
}

@interface AVPlayer (MFL7Skip)
@end
@implementation AVPlayer (MFL7Skip)
- (void)mfl7_play { MFL7Track(self); [self mfl7_play]; }
- (void)mfl7_replaceCurrentItemWithPlayerItem:(AVPlayerItem *)item { MFL7Track(self); [self mfl7_replaceCurrentItemWithPlayerItem:item]; }
- (void)mfl7_setRate:(float)r { MFL7Track(self); [self mfl7_setRate:r]; }
@end

static void MFL7Swap(SEL a, SEL b) {
    Method m1 = class_getInstanceMethod([AVPlayer class], a);
    Method m2 = class_getInstanceMethod([AVPlayer class], b);
    if (m1 && m2) method_exchangeImplementations(m1, m2);
}

static void MFL7SkipPlayer(AVPlayer *p) {
    AVPlayerItem *item = p.currentItem;
    if (!item) return;
    __block BOOL ended = NO;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    id obs = [nc addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:item queue:[NSOperationQueue mainQueue]
                         usingBlock:^(NSNotification *n) { ended = YES; }];
    CMTime d = item.duration;
    if (CMTIME_IS_NUMERIC(d) && CMTimeGetSeconds(d) > 0.5) {
        // Duration is known: jump to the very end, the player then finishes by itself.
        [p seekToTime:CMTimeSubtract(d, CMTimeMake(1, 10)) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
    }
    // Duration unknown / stuck / seek did nothing: tell the app the item finished.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [nc removeObserver:obs];
        if (!ended && p.currentItem == item) {
            [nc postNotificationName:AVPlayerItemDidPlayToEndTimeNotification object:item];
        }
    });
}

static void MFL7CollectWebViews(UIView *v, NSMutableArray *out) {
    if ([v isKindOfClass:[WKWebView class]]) [out addObject:v];
    for (UIView *s in v.subviews) MFL7CollectWebViews(s, out);
}

static NSUInteger MFL7SkipAll(void) {
    NSUInteger count = 0;
    NSArray *all; @synchronized (gPlayers) { all = gPlayers.allObjects; }
    NSMutableArray *active = [NSMutableArray array];
    for (AVPlayer *p in all) {
        if (!p.currentItem) continue;
        if (p.rate > 0 || p.timeControlStatus != AVPlayerTimeControlStatusPaused) [active addObject:p];
    }
    if (active.count == 0 && gLastPlayer.currentItem) [active addObject:gLastPlayer];
    for (AVPlayer *p in active) { MFL7SkipPlayer(p); count++; }

    // Web based players (embedded <video>)
    NSString *js = @"(function(){var n=0;document.querySelectorAll('video,audio').forEach(function(v){try{"
                   "if(isFinite(v.duration)&&v.duration>0){v.currentTime=v.duration;}else{v.dispatchEvent(new Event('ended'));}n++;}catch(e){}});return n;})()";
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            NSMutableArray *wv = [NSMutableArray array];
            MFL7CollectWebViews(w, wv);
            for (WKWebView *web in wv) { [web evaluateJavaScript:js completionHandler:nil]; count++; }
        }
    }
    return count;
}

@interface MFL7PassWindow : UIWindow
@end
@implementation MFL7PassWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = [super hitTest:p withEvent:e];
    return (v == self || v == self.rootViewController.view) ? nil : v;
}
@end

@interface MFL7SkipUI : NSObject
+ (void)show;
@end
static MFL7PassWindow *gWin;
static UIButton *gBtn;

@implementation MFL7SkipUI
+ (void)toast:(NSString *)t {
    UILabel *l = [[UILabel alloc] init];
    l.text = [NSString stringWithFormat:@"  %@  ", t];
    l.textColor = UIColor.whiteColor; l.font = [UIFont boldSystemFontOfSize:14];
    l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.8];
    l.layer.cornerRadius = 12; l.clipsToBounds = YES;
    [l sizeToFit]; l.frame = CGRectInset(l.frame, 0, -8);
    UIView *host = gWin.rootViewController.view;
    l.center = CGPointMake(host.bounds.size.width / 2, host.bounds.size.height - 120);
    [host addSubview:l];
    [UIView animateWithDuration:0.4 delay:1.2 options:0 animations:^{ l.alpha = 0; } completion:^(BOOL f) { [l removeFromSuperview]; }];
}
+ (void)tap { NSUInteger n = MFL7SkipAll(); [self toast:n ? @"Skip sent" : @"No player found"]; }
+ (void)pan:(UIPanGestureRecognizer *)g {
    UIView *v = g.view; CGPoint t = [g translationInView:v.superview];
    v.center = CGPointMake(v.center.x + t.x, v.center.y + t.y);
    [g setTranslation:CGPointZero inView:v.superview];
}
+ (void)show {
    if (gWin) return;
    UIWindowScene *scene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes)
        if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)s; break; }
    if (!scene) return;
    gWin = [[MFL7PassWindow alloc] initWithWindowScene:scene];
    gWin.windowLevel = UIWindowLevelAlert + 50;
    gWin.backgroundColor = UIColor.clearColor;
    UIViewController *vc = [UIViewController new]; vc.view.backgroundColor = UIColor.clearColor;
    gWin.rootViewController = vc;
    gBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    gBtn.frame = CGRectMake(scene.coordinateSpace.bounds.size.width - 90, 180, 80, 38);
    [gBtn setTitle:@"⏭ Skip" forState:UIControlStateNormal];
    gBtn.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    gBtn.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.85];
    gBtn.layer.cornerRadius = 19;
    [gBtn addTarget:self action:@selector(tap) forControlEvents:UIControlEventTouchUpInside];
    [gBtn addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
    [vc.view addSubview:gBtn];
    gWin.hidden = NO;
}
@end

__attribute__((constructor)) static void MFL7SkipInit(void) {
    gPlayers = [NSHashTable weakObjectsHashTable];
    MFL7Swap(@selector(play), @selector(mfl7_play));
    MFL7Swap(@selector(replaceCurrentItemWithPlayerItem:), @selector(mfl7_replaceCurrentItemWithPlayerItem:));
    MFL7Swap(@selector(setRate:), @selector(mfl7_setRate:));
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [MFL7SkipUI show]; });
        }];
}
