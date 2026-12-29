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

static NSString *gLastInfo = @"";

static void MFL7SkipPlayer(AVPlayer *p) {
    AVPlayerItem *item = p.currentItem;
    if (!item) return;
    CMTime d0 = item.duration;
    gLastInfo = [NSString stringWithFormat:@"dur=%.1f cur=%.1f rate=%.1f st=%ld",
                 CMTIME_IS_NUMERIC(d0) ? CMTimeGetSeconds(d0) : -1.0, CMTimeGetSeconds(p.currentTime), p.rate, (long)p.timeControlStatus];
    __block BOOL ended = NO;
    __block int tries = 0;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    id obs = [nc addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:item queue:[NSOperationQueue mainQueue]
                         usingBlock:^(NSNotification *n) { ended = YES; }];
    __block void (^step)(void) = nil;
    step = ^{
        if (ended || p.currentItem != item || tries >= 16) {
            [nc removeObserver:obs];
            if (!ended && p.currentItem == item) [nc postNotificationName:AVPlayerItemDidPlayToEndTimeNotification object:item];
            step = nil;
            return;
        }
        tries++;
        CMTime d = item.duration;
        if (CMTIME_IS_NUMERIC(d) && CMTimeGetSeconds(d) > 0.5) {
            // Keep seeking to the end: the room sync may pull the player back, so repeat for ~4 seconds.
            [p seekToTime:CMTimeSubtract(d, CMTimeMake(5, 100)) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
        }
        [p play];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), step);
    };
    step();
}

static void MFL7CollectWebViews(UIView *v, NSMutableArray *out) {
    if ([v isKindOfClass:[WKWebView class]]) [out addObject:v];
    for (UIView *s in v.subviews) MFL7CollectWebViews(s, out);
}

// ---- Rave's own "Skip This Video" (force skip) -------------------------------------------
static NSArray<NSString *> *MFL7Labels(void) {
    return @[@"Skip This Video", @"\u062a\u062e\u0637\u064a \u0647\u0630\u0627 \u0627\u0644\u0641\u064a\u062f\u064a\u0648"];
}
static BOOL MFL7Match(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return NO;
    for (NSString *k in MFL7Labels())
        if ([s rangeOfString:k options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    return NO;
}
static BOOL MFL7Press(id obj, int depth) {
    if (!obj || depth > 40) return NO;
    NSString *lbl = nil;
    @try { lbl = [obj accessibilityLabel]; } @catch (NSException *e) {}
    NSString *title = nil;
    if ([obj isKindOfClass:[UIButton class]]) title = [(UIButton *)obj titleForState:UIControlStateNormal];
    if (MFL7Match(lbl) || MFL7Match(title)) {
        if ([obj isKindOfClass:[UIControl class]]) { [(UIControl *)obj sendActionsForControlEvents:UIControlEventTouchUpInside]; return YES; }
        BOOL ok = NO;
        @try { ok = [obj accessibilityActivate]; } @catch (NSException *e) {}
        if (ok) return YES;
    }
    NSArray *els = nil;
    @try { els = [obj accessibilityElements]; } @catch (NSException *e) {}
    if (els.count == 0) {
        NSInteger n = 0;
        @try { n = [obj accessibilityElementCount]; } @catch (NSException *e) {}
        if (n > 0 && n < 400) {
            NSMutableArray *tmp = [NSMutableArray array];
            for (NSInteger i = 0; i < n; i++) { id e = nil; @try { e = [obj accessibilityElementAtIndex:i]; } @catch (NSException *x) {} if (e) [tmp addObject:e]; }
            els = tmp;
        }
    }
    for (id e in els) if (MFL7Press(e, depth + 1)) return YES;
    if ([obj isKindOfClass:[UIView class]]) for (UIView *sv in ((UIView *)obj).subviews) if (MFL7Press(sv, depth + 1)) return YES;
    return NO;
}
static BOOL MFL7PressRaveSkip(void) {
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if ([w isKindOfClass:NSClassFromString(@"MFL7PassWindow")]) continue;
            if (MFL7Press(w, 0)) return YES;
        }
    }
    return NO;
}

static int gMode = 1;

static NSUInteger MFL7SkipAll(void) {
    if (gMode == 4) { if (MFL7PressRaveSkip()) { gLastInfo = @"mode4 Rave button"; return 1; } gLastInfo = @"mode4 button not found"; return 0; }
    NSUInteger count = 0;
    NSArray *all; @synchronized (gPlayers) { all = gPlayers.allObjects; }
    NSMutableArray *active = [NSMutableArray array];
    for (AVPlayer *p in all) {
        if (!p.currentItem) continue;
        if (p.rate > 0 || p.timeControlStatus != AVPlayerTimeControlStatusPaused) [active addObject:p];
    }
    if (active.count == 0 && gLastPlayer.currentItem) [active addObject:gLastPlayer];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (AVPlayer *p in active) {
        AVPlayerItem *item = p.currentItem;
        if (!item) continue;
        if (gMode == 1) {
            // remove the stuck item from the player
            [p pause];
            [p replaceCurrentItemWithPlayerItem:nil];
            gLastInfo = @"mode1 item removed";
        } else if (gMode == 2) {
            // tell the app the item failed AND finished
            NSError *err = [NSError errorWithDomain:AVFoundationErrorDomain code:-11800 userInfo:nil];
            [nc postNotificationName:AVPlayerItemFailedToPlayToEndTimeNotification object:item userInfo:@{AVPlayerItemFailedToPlayToEndTimeErrorKey: err}];
            [nc postNotificationName:AVPlayerItemDidPlayToEndTimeNotification object:item];
            gLastInfo = @"mode2 fail+end notifications";
        } else {
            MFL7SkipPlayer(p);
        }
        count++;
    }
    if (gMode == 3) {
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
+ (void)tap { NSUInteger n = MFL7SkipAll(); [self toast:n ? [NSString stringWithFormat:@"%@  %@", gLastInfo, @""] : [NSString stringWithFormat:@"mode%d: nothing found", gMode]]; }
+ (void)longPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    gMode = gMode % 4 + 1;
    [gBtn setTitle:[NSString stringWithFormat:@"\u23ED %d", gMode] forState:UIControlStateNormal];
    [self toast:[NSString stringWithFormat:@"Mode %d selected", gMode]];
}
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
    [gBtn setTitle:@"\u23ED 1" forState:UIControlStateNormal];
    gBtn.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    gBtn.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.85];
    gBtn.layer.cornerRadius = 19;
    [gBtn addTarget:self action:@selector(tap) forControlEvents:UIControlEventTouchUpInside];
    [gBtn addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
    [gBtn addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPress:)]];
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
