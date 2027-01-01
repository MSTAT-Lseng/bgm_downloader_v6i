#import "SourcePlayerBridge.h"
@import FSPlayer;
@import AVFAudio;
@import MediaPlayer;
#import <math.h>
#import <os/log.h>
#import <pthread.h>
#import <time.h>

static NSTimeInterval BGMPlayerClock(void) {
    struct timespec time;
    clock_gettime(CLOCK_MONOTONIC, &time);
    return time.tv_sec + time.tv_nsec / 1000000000.0;
}

static void BGMPlayerLog(NSString *message) {
    // Capture time on the emitting thread, without a dispatch through the main queue.
    NSTimeInterval monotonic = BGMPlayerClock();
    NSDate *date = NSDate.date;
    uint64_t threadID = 0;
    pthread_threadid_np(NULL, &threadID);
    static os_log_t log;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        log = os_log_create("m20.bgm.downloader.v5", "NativePlayer");
    });
    NSMutableDictionary *threadDictionary = NSThread.currentThread.threadDictionary;
    NSISO8601DateFormatter *formatter = threadDictionary[@"BGMPlayerLogDateFormatter"];
    if (!formatter) {
        formatter = [[NSISO8601DateFormatter alloc] init];
        formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
        threadDictionary[@"BGMPlayerLogDateFormatter"] = formatter;
    }
    os_log_with_type(log, OS_LOG_TYPE_DEFAULT,
        "[NativePlayer] %{public}@ mono=%.6f thread=0x%llx main=%d %{public}@",
        [formatter stringFromDate:date], monotonic, (unsigned long long)threadID, NSThread.isMainThread, message);
}

static void BGMPlayerTrace(NSString *traceID, NSTimeInterval startedAt, NSString *event) {
    if (!traceID) return;
    BGMPlayerLog([NSString stringWithFormat:@"trace=%@ elapsed=%.3fms %@",
        traceID, (BGMPlayerClock() - startedAt) * 1000, event]);
}

static void BGMInstallPlayerLogging(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // FSPlayer's handler is process-wide. Do not capture a host or accumulate
        // fragments: av_dump_format emits partial lines on multiple threads.
        [FSPlayer setLogHandler:^(FSLogLevel level, NSString *tag, NSString *message) {
            @autoreleasepool {
                BGMPlayerLog([NSString stringWithFormat:@"[FSPlayer][%@][level=%d] %@", tag, level, message]);
            }
        }];
    });
}

/// A slim video scrubber with a full-height hit region and adjustable accessibility support.
@interface BGMSourceSeekBar : UIControl
@property (nonatomic) float value;
@property (nonatomic, getter=isScrubbing) BOOL scrubbing;
@property (nonatomic, strong) UIPanGestureRecognizer *scrubPan;
@end

@implementation BGMSourceSeekBar
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = UIColor.clearColor;
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
        self.tintColor = UIColor.whiteColor;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitAdjustable;
        self.scrubPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(scrub:)];
        self.scrubPan.maximumNumberOfTouches = 1;
        [self addGestureRecognizer:self.scrubPan];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(seekToTap:)];
        [tap requireGestureRecognizerToFail:self.scrubPan];
        [self addGestureRecognizer:tap];
        [self setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    }
    return self;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 44); }
- (void)setValue:(float)value {
    _value = isfinite(value) ? fmaxf(0, fminf(1, value)) : 0;
    [self setNeedsDisplay];
}
- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    self.scrubPan.enabled = enabled;
    self.accessibilityTraits = UIAccessibilityTraitAdjustable | (enabled ? 0 : UIAccessibilityTraitNotEnabled);
    [self setNeedsDisplay];
}
- (void)tintColorDidChange { [super tintColorDidChange]; [self setNeedsDisplay]; }
- (void)drawRect:(CGRect)rect {
    CGFloat inset = 7;
    CGFloat width = MAX(0, CGRectGetWidth(self.bounds) - inset * 2);
    CGFloat height = self.isScrubbing ? 5 : 3;
    CGFloat centerY = CGRectGetMidY(self.bounds);
    CGRect track = CGRectMake(inset, centerY - height / 2, width, height);
    [[UIColor.whiteColor colorWithAlphaComponent:self.enabled ? 0.3 : 0.15] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:track cornerRadius:height / 2] fill];
    CGFloat progress = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? 1 - self.value : self.value;
    CGFloat thumbX = inset + width * progress;
    CGRect fill = track;
    fill.origin.x = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? thumbX : inset;
    fill.size.width = width * self.value;
    [[self.tintColor colorWithAlphaComponent:self.enabled ? 1 : 0.4] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:fill cornerRadius:height / 2] fill];
    CGFloat radius = self.isScrubbing ? 7 : 4;
    if (self.enabled) [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(thumbX - radius, centerY - radius, radius * 2, radius * 2)] fill];
}
- (void)updateLocation:(CGPoint)location {
    CGFloat width = CGRectGetWidth(self.bounds) - 14;
    if (width <= 0) return;
    float value = (float)((location.x - 7) / width);
    self.value = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? 1 - value : value;
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}
- (BOOL)beginTracking:(UITouch *)touch withEvent:(UIEvent *)event {
    // Gesture recognizers own the sequence, including arbitration with navigation gestures.
    return NO;
}
- (void)scrub:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.scrubbing = YES;
        [self sendActionsForControlEvents:UIControlEventTouchDown];
    }
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged || pan.state == UIGestureRecognizerStateEnded) {
        [self updateLocation:[pan locationInView:self]];
    }
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
        self.scrubbing = NO;
        [self sendActionsForControlEvents:pan.state == UIGestureRecognizerStateEnded ? UIControlEventTouchUpInside : UIControlEventTouchCancel];
        [self setNeedsDisplay];
    }
}
- (void)seekToTap:(UITapGestureRecognizer *)tap {
    if (!self.enabled || tap.state != UIGestureRecognizerStateRecognized) return;
    self.scrubbing = YES;
    [self sendActionsForControlEvents:UIControlEventTouchDown];
    [self updateLocation:[tap locationInView:self]];
    self.scrubbing = NO;
    [self sendActionsForControlEvents:UIControlEventTouchUpInside];
    [self setNeedsDisplay];
}
- (void)adjustValue:(float)delta {
    if (!self.enabled) return;
    self.value += delta;
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}
- (void)accessibilityIncrement { [self adjustValue:0.05]; }
- (void)accessibilityDecrement { [self adjustValue:-0.05]; }
@end

/// Keep playback controls visible for the lifetime of the system speed menu.
@interface BGMSourceSpeedButton : UIButton
@property (nonatomic, copy) void (^menuVisibilityChanged)(BOOL visible);
@end

@implementation BGMSourceSpeedButton
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willDisplayMenuForConfiguration:configuration animator:animator];
    if (self.menuVisibilityChanged) self.menuVisibilityChanged(YES);
}
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willEndForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willEndForConfiguration:configuration animator:animator];
    __weak typeof(self) weakSelf = self;
    void (^completion)(void) = ^{
        if (weakSelf.menuVisibilityChanged) weakSelf.menuVisibilityChanged(NO);
    };
    if (animator) [animator addCompletion:completion]; else completion();
}
@end

@class BGMSourceFullscreenController;

static const float BGMDefaultLongPressPlaybackRate = 2.0f;
static const NSTimeInterval BGMDefaultDoubleTapSeekInterval = 10.0;

typedef NS_ENUM(NSInteger, BGMPlayerPanMode) {
    BGMPlayerPanModeNone = 0,
    BGMPlayerPanModeBrightness,
    BGMPlayerPanModeVolume,
    BGMPlayerPanModeSeek
};

@interface BGMSourcePlayerHost () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) FSPlayer *player;
@property (nonatomic, strong) NSMutableArray<id> *playerObservers;
@property (nonatomic, strong) NSMutableArray<id> *lifecycleObservers;
@property (nonatomic, strong) NSTimer *progressTimer;
@property (nonatomic, strong) NSTimer *controlsTimer;
@property (nonatomic) NSUInteger playbackGeneration;
@property (nonatomic, copy) NSString *playbackTraceID;
@property (nonatomic) NSTimeInterval playbackTraceStartedAt;
@property (nonatomic) BOOL wantsPlayback;
@property (nonatomic) BOOL playerVisible;
@property (nonatomic) BOOL appActive;
@property (nonatomic) BOOL appInBackground;
@property (nonatomic) BOOL needsDecoderRecovery;
@property (nonatomic) BOOL firstVideoFrameRendered;
@property (nonatomic) BOOL pictureInPicturePrepared;
@property (nonatomic) BOOL pictureInPictureStartPending;
@property (nonatomic) NSUInteger pictureInPictureStartAttempt;
@property (nonatomic) BOOL audioInterrupted;
@property (nonatomic) BOOL restoringAfterInterruption;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL seeking;
@property (nonatomic) BOOL fullscreenCovered;
@property (nonatomic) BOOL fullscreenTransition;
@property (nonatomic) BOOL fullscreenLayout;
@property (nonatomic) BOOL pendingFullscreenExit;
@property (nonatomic) BOOL audioSessionActive;
@property (nonatomic) NSTimeInterval lastAmbientSampleAt;
@property (nonatomic) BOOL ambientActive;
@property (nonatomic) float selectedPlaybackRate;
@property (nonatomic) BOOL temporaryDoubleSpeed;
@property (nonatomic) BOOL speedMenuVisible;
@property (nonatomic, strong) UITapGestureRecognizer *seekDoubleTap;
@property (nonatomic, strong) UILongPressGestureRecognizer *speedLongPress;
@property (nonatomic, strong) UIPanGestureRecognizer *playerPan;
@property (nonatomic) BGMPlayerPanMode activePanMode;
@property (nonatomic) CGFloat panStartValue;
@property (nonatomic) NSTimeInterval panStartTime;
@property (nonatomic) NSTimeInterval panTargetTime;
@property (nonatomic) BOOL panSeeking;
@property (nonatomic, strong) MPVolumeView *volumeView;
@property (nonatomic, weak) UISlider *volumeSlider;
@property (nonatomic, strong) NSTimer *volumeViewHideTimer;
@property (nonatomic, strong) UIView *renderContainer;
@property (nonatomic, strong) UIView *titleBar;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *backButton;
@property (nonatomic, strong) NSLayoutConstraint *titleLeadingPadding;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIButton *fullscreenButton;
@property (nonatomic, strong) BGMSourceSpeedButton *speedButton;
@property (nonatomic, strong) NSLayoutConstraint *speedMinimumWidth;
@property (nonatomic, strong) NSLayoutConstraint *speedCollapsedWidth;
@property (nonatomic, strong) UIView *speedFeedbackBox;
@property (nonatomic, strong) UILabel *speedFeedbackLabel;
@property (nonatomic, strong) UIView *gestureFeedbackBox;
@property (nonatomic, strong) UIImageView *gestureFeedbackIcon;
@property (nonatomic, strong) UILabel *gestureFeedbackLabel;
@property (nonatomic, strong) UIProgressView *gestureFeedbackProgress;
@property (nonatomic, strong) UIView *backwardFeedback;
@property (nonatomic, strong) UILabel *backwardFeedbackLabel;
@property (nonatomic, strong) UIView *forwardFeedback;
@property (nonatomic, strong) UILabel *forwardFeedbackLabel;
@property (nonatomic, strong) NSTimer *gestureFeedbackTimer;
@property (nonatomic, strong) BGMSourceSeekBar *seekSlider;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIView *statusOverlay;
@property (nonatomic, strong) UIImageView *statusImageView;
@property (nonatomic, strong) NSLayoutConstraint *statusImageWidth;
@property (nonatomic, strong) NSLayoutConstraint *statusImageHeight;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIActivityIndicatorView *statusSpinner;
@property (nonatomic, strong) UIStackView *statusActionRow;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, strong) UIButton *browserButton;
@property (nonatomic, strong) UIView *controlBar;
@property (nonatomic, strong) NSLayoutConstraint *controlsTopPadding;
@property (nonatomic, strong) NSLayoutConstraint *controlsBottomPadding;
@property (nonatomic, weak) UIGestureRecognizer *navigationPopGesture;
@property (nonatomic, weak) UIGestureRecognizer *navigationContentPopGesture;
@property (nonatomic, strong) BGMSourceFullscreenController *fullscreenController;
@property (nonatomic, weak) UIView *inlineSuperview;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *inlineConstraints;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *fullscreenConstraints;
@property (nonatomic) NSUInteger inlineIndex;
@property (nonatomic) CGRect inlineFrame;
@property (nonatomic) BOOL inlineTranslatesMask;
- (void)reconcilePlayback;
- (void)restoreInlineHost;
- (void)fullscreenVisibilityChanged:(BOOL)visible;
- (void)hideControls;
- (void)updateControlsForFullscreen:(BOOL)fullscreen;
- (void)refreshVideoRenderer;
@end

static CGSize BGMSizeAspectFit(CGSize content, CGSize container) {
    if (content.width <= 0 || content.height <= 0 || container.width <= 0 || container.height <= 0) return container;
    CGFloat scale = MIN(container.width / content.width, container.height / content.height);
    return CGSizeMake(content.width * scale, content.height * scale);
}

@interface BGMSourceFullscreenAnimator : NSObject <UIViewControllerAnimatedTransitioning>
@property (nonatomic, weak) BGMSourcePlayerHost *host;
@property (nonatomic) BOOL presenting;
@end

@interface BGMSourceFullscreenController : UIViewController <UIViewControllerTransitioningDelegate>
@property (nonatomic, weak) BGMSourcePlayerHost *host;
@end

@implementation BGMSourceFullscreenAnimator
- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)transitionContext {
    if (!transitionContext.isAnimated) return 0;
    return UIAccessibilityIsReduceMotionEnabled() ? 0.15 : 0.32;
}

- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
    UIView *container = context.containerView;
    UIViewController *from = [context viewControllerForKey:UITransitionContextFromViewControllerKey];
    UIViewController *to = [context viewControllerForKey:UITransitionContextToViewControllerKey];
    UIView *fromView = [context viewForKey:UITransitionContextFromViewKey] ?: from.view;
    UIView *toView = [context viewForKey:UITransitionContextToViewKey] ?: to.view;
    UIView *playerView = self.presenting ? toView : fromView;
    if (self.presenting) {
        toView.frame = [context finalFrameForViewController:to];
        [container addSubview:toView];
    } else {
        // UIKit supplies the returning portrait view and its rotation transform.
        toView.frame = [context finalFrameForViewController:to];
        [container insertSubview:toView belowSubview:fromView];
    }
    [toView layoutIfNeeded];
    [playerView layoutIfNeeded];
    CGPoint fullscreenCenter = playerView.center;
    CGAffineTransform fullscreenTransform = playerView.transform;
    UIView *inlineParent = self.host.inlineSuperview;
    [inlineParent layoutIfNeeded];
    CGRect inlineRect = self.host.inlineFrame;
    // Map all three corners, preserving UIKit's orientation transform instead of
    // reducing the portrait player to an axis-aligned rectangle in landscape.
    CGPoint origin = [inlineParent convertPoint:inlineRect.origin toView:container];
    CGPoint horizontal = [inlineParent convertPoint:CGPointMake(CGRectGetMaxX(inlineRect), CGRectGetMinY(inlineRect)) toView:container];
    CGPoint vertical = [inlineParent convertPoint:CGPointMake(CGRectGetMinX(inlineRect), CGRectGetMaxY(inlineRect)) toView:container];
    CGPoint inlineCenter = CGPointMake((horizontal.x + vertical.x) / 2, (horizontal.y + vertical.y) / 2);
    CGSize fullscreenSize = playerView.bounds.size;
    CGFloat inlineWidth = hypot(horizontal.x - origin.x, horizontal.y - origin.y);
    CGFloat inlineHeight = hypot(vertical.x - origin.x, vertical.y - origin.y);
    BOOL hasInlineTarget = inlineParent.window && fullscreenSize.width > 0 && fullscreenSize.height > 0
        && inlineWidth > 0 && inlineHeight > 0 && inlineRect.size.width > 0 && inlineRect.size.height > 0;
    BOOL fadeOnly = UIAccessibilityIsReduceMotionEnabled() || !hasInlineTarget || !self.host;
    UIView *dimmingView = [[UIView alloc] initWithFrame:container.bounds];
    dimmingView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dimmingView.backgroundColor = UIColor.blackColor;
    dimmingView.alpha = self.presenting ? 0 : 1;
    [container insertSubview:dimmingView belowSubview:playerView];
    if (fadeOnly) {
        if (self.presenting) playerView.alpha = 0;
        [UIView animateWithDuration:[self transitionDuration:context] delay:0
            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState
            animations:^{
                dimmingView.alpha = self.presenting ? 1 : 0;
                playerView.alpha = self.presenting ? 1 : 0;
            } completion:^(BOOL finished) {
                BOOL completed = !context.transitionWasCancelled;
                [UIView performWithoutAnimation:^{
                    if (!self.presenting && completed) [self.host restoreInlineHost];
                    [dimmingView removeFromSuperview];
                    if (!self.presenting && completed) [playerView removeFromSuperview];
                    playerView.alpha = 1;
                    if (self.presenting && !completed) [self.host restoreInlineHost];
                }];
                [context completeTransition:completed];
            }];
        return;
    }

    // Use a black clipping wrapper with uniform video scaling and pre-sized target
    // bounds so the video never squashes mid-transition or resizes its Metal drawable
    // after landing in portrait.
    CGAffineTransform inlineRotation = CGAffineTransformMake(
        (horizontal.x - origin.x) / inlineWidth, (horizontal.y - origin.y) / inlineWidth,
        (vertical.x - origin.x) / inlineHeight, (vertical.y - origin.y) / inlineHeight, 0, 0);
    CGSize videoSize = self.host.player.naturalSize;
    if (videoSize.width <= 0 || videoSize.height <= 0 || !isfinite(videoSize.width) || !isfinite(videoSize.height)) {
        videoSize = CGSizeMake(16, 9);
    }
    CGSize fitFullscreen = BGMSizeAspectFit(videoSize, fullscreenSize);
    CGSize fitInline = BGMSizeAspectFit(videoSize, inlineRect.size);
    CGFloat inlineToFullscreenScale = (fitFullscreen.width > 0 && fitInline.width > 0)
        ? (fitInline.width / fitFullscreen.width)
        : MIN(inlineRect.size.width / fullscreenSize.width, inlineRect.size.height / fullscreenSize.height);
    if (!isfinite(inlineToFullscreenScale) || inlineToFullscreenScale <= 0) inlineToFullscreenScale = 1;

    UIView *clipView = [[UIView alloc] init];
    clipView.backgroundColor = UIColor.blackColor;
    clipView.clipsToBounds = YES;
    [container insertSubview:clipView aboveSubview:playerView];

    BGMSourcePlayerHost *host = self.host;
    [host hideControls];
    if (!self.presenting) [host updateControlsForFullscreen:NO];
    [NSLayoutConstraint deactivateConstraints:host.fullscreenConstraints];
    [host removeFromSuperview];
    host.translatesAutoresizingMaskIntoConstraints = YES;
    host.autoresizingMask = UIViewAutoresizingNone;
    host.transform = CGAffineTransformIdentity;
    playerView.hidden = YES;

    CGSize targetHostSize = self.presenting ? fullscreenSize : inlineRect.size;
    host.bounds = CGRectMake(0, 0, targetHostSize.width, targetHostSize.height);
    [clipView addSubview:host];
    [host layoutIfNeeded];
    [host refreshVideoRenderer];

    CGFloat initialHostScale = self.presenting ? inlineToFullscreenScale : (1.0 / inlineToFullscreenScale);
    if (self.presenting) {
        clipView.bounds = CGRectMake(0, 0, inlineWidth, inlineHeight);
        clipView.center = inlineCenter;
        clipView.transform = inlineRotation;
        host.center = CGPointMake(inlineWidth / 2, inlineHeight / 2);
    } else {
        clipView.bounds = CGRectMake(0, 0, fullscreenSize.width, fullscreenSize.height);
        clipView.center = fullscreenCenter;
        clipView.transform = fullscreenTransform;
        host.center = CGPointMake(fullscreenSize.width / 2, fullscreenSize.height / 2);
    }
    host.transform = CGAffineTransformMakeScale(initialHostScale, initialHostScale);

    [UIView animateWithDuration:[self transitionDuration:context] delay:0
        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState
        animations:^{
            dimmingView.alpha = self.presenting ? 1 : 0;
            if (self.presenting) {
                clipView.bounds = CGRectMake(0, 0, fullscreenSize.width, fullscreenSize.height);
                clipView.center = fullscreenCenter;
                clipView.transform = fullscreenTransform;
                host.center = CGPointMake(fullscreenSize.width / 2, fullscreenSize.height / 2);
            } else {
                clipView.bounds = CGRectMake(0, 0, inlineWidth, inlineHeight);
                clipView.center = inlineCenter;
                clipView.transform = inlineRotation;
                host.center = CGPointMake(inlineWidth / 2, inlineHeight / 2);
            }
            host.transform = CGAffineTransformIdentity;
        } completion:^(BOOL finished) {
            BOOL completed = !context.transitionWasCancelled;
            [UIView performWithoutAnimation:^{
                if ((self.presenting && completed) || (!self.presenting && !completed)) {
                    [host removeFromSuperview];
                    host.transform = CGAffineTransformIdentity;
                    host.translatesAutoresizingMaskIntoConstraints = NO;
                    [playerView addSubview:host];
                    [NSLayoutConstraint activateConstraints:host.fullscreenConstraints];
                    if (!self.presenting) [host updateControlsForFullscreen:YES];
                    [playerView layoutIfNeeded];
                    [host refreshVideoRenderer];
                } else {
                    [host restoreInlineHost];
                }
                playerView.hidden = NO;
                [clipView removeFromSuperview];
                [dimmingView removeFromSuperview];
                if (!self.presenting && completed) [playerView removeFromSuperview];
            }];
            [context completeTransition:completed];
        }];
}
@end

@implementation BGMSourceFullscreenController
- (void)loadView {
    self.view = [[UIView alloc] init];
    self.view.backgroundColor = UIColor.blackColor;
}
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationLandscapeRight; }
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
- (id<UIViewControllerAnimatedTransitioning>)animationControllerForPresentedController:(UIViewController *)presented
    presentingController:(UIViewController *)presenting sourceController:(UIViewController *)source {
    BGMSourceFullscreenAnimator *animator = [[BGMSourceFullscreenAnimator alloc] init];
    animator.host = self.host;
    animator.presenting = YES;
    return animator;
}
- (id<UIViewControllerAnimatedTransitioning>)animationControllerForDismissedController:(UIViewController *)dismissed {
    BGMSourceFullscreenAnimator *animator = [[BGMSourceFullscreenAnimator alloc] init];
    animator.host = self.host;
    animator.presenting = NO;
    return animator;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.host fullscreenVisibilityChanged:YES];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (!self.isBeingDismissed) [self.host fullscreenVisibilityChanged:NO];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (!self.presentingViewController) [self.host restoreInlineHost];
}
@end

static BOOL BGMValidHeaderName(NSString *name) {
    if (name.length == 0) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"];
    return [name rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
}

static BOOL BGMValidHeaderValue(NSString *value) {
    return [value rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound;
}

static BOOL BGMCookieMatchesURL(NSHTTPCookie *cookie, NSURL *URL) {
    NSString *host = URL.host.lowercaseString;
    NSString *domain = cookie.domain.lowercaseString;
    while ([domain hasPrefix:@"."]) domain = [domain substringFromIndex:1];
    if (host.length == 0 || domain.length == 0) return NO;
    if (![host isEqualToString:domain] && ![host hasSuffix:[@"." stringByAppendingString:domain]]) return NO;
    if (cookie.secure && ![URL.scheme.lowercaseString isEqualToString:@"https"]) return NO;
    if (cookie.expiresDate && [cookie.expiresDate timeIntervalSinceNow] <= 0) return NO;
    NSString *path = URL.path.length ? URL.path : @"/";
    NSString *cookiePath = cookie.path.length ? cookie.path : @"/";
    if (![path hasPrefix:cookiePath]) return NO;
    if (path.length > cookiePath.length && ![cookiePath hasSuffix:@"/"] && [path characterAtIndex:cookiePath.length] != '/') return NO;
    return BGMValidHeaderName(cookie.name) && BGMValidHeaderValue(cookie.value);
}

static NSString *BGMTimeString(NSTimeInterval seconds) {
    if (!isfinite(seconds) || seconds < 0) seconds = 0;
    // Avoid integer overflow for malformed stream metadata.
    NSInteger total = (NSInteger)MIN(floor(seconds), 359999999.0);
    if (total >= 3600) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)(total / 3600), (long)(total / 60 % 60), (long)(total % 60)];
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(total / 60), (long)(total % 60)];
}

@implementation BGMSourcePlayerHost

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = UIColor.blackColor;
        self.playerVisible = YES;
        self.selectedPlaybackRate = 1;
        _longPressPlaybackRate = BGMDefaultLongPressPlaybackRate;
        _doubleTapSeekInterval = BGMDefaultDoubleTapSeekInterval;
        self.appActive = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
        self.appInBackground = UIApplication.sharedApplication.applicationState == UIApplicationStateBackground;
        self.playerObservers = [NSMutableArray array];
        self.lifecycleObservers = [NSMutableArray array];
        [self configureControls];
        [self observeLifecycle];
    }
    return self;
}

- (void)observeLifecycle {
    NSArray<NSNotificationName> *names = @[UIApplicationWillResignActiveNotification, UIApplicationDidEnterBackgroundNotification,
        UIApplicationDidBecomeActiveNotification, AVAudioSessionInterruptionNotification,
        AVAudioSessionRouteChangeNotification, UIAccessibilityVoiceOverStatusDidChangeNotification];
    __weak typeof(self) weakSelf = self;
    for (NSNotificationName name in names) {
        BOOL audio = [name isEqualToString:AVAudioSessionInterruptionNotification] || [name isEqualToString:AVAudioSessionRouteChangeNotification];
        id token = [NSNotificationCenter.defaultCenter addObserverForName:name object:audio ? AVAudioSession.sharedInstance : nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                __strong typeof(weakSelf) self = weakSelf;
                if ([note.name isEqualToString:UIApplicationDidBecomeActiveNotification]) [self applicationActive:note];
                else if ([note.name isEqualToString:AVAudioSessionInterruptionNotification]) [self audioInterruption:note];
                else if ([note.name isEqualToString:AVAudioSessionRouteChangeNotification]) [self audioRouteChanged:note];
                else if ([note.name isEqualToString:UIAccessibilityVoiceOverStatusDidChangeNotification]) [self voiceOverChanged:note];
                else [self applicationInactive:note];
            }];
        [self.lifecycleObservers addObject:token];
    }
}

- (UIButton *)controlWithSymbol:(NSString *)symbol label:(NSString *)label action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tintColor = UIColor.whiteColor;
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    button.accessibilityLabel = label;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.widthAnchor constraintEqualToConstant:44].active = YES;
    [button.heightAnchor constraintEqualToConstant:44].active = YES;
    return button;
}

- (void)configureControls {
    self.renderContainer = [[UIView alloc] initWithFrame:self.bounds];
    self.renderContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:self.renderContainer];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleControls)];
    tap.delegate = self;
    [self addGestureRecognizer:tap];
    self.seekDoubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleSeekDoubleTap:)];
    self.seekDoubleTap.numberOfTapsRequired = 2;
    self.seekDoubleTap.delegate = self;
    [self addGestureRecognizer:self.seekDoubleTap];
    [tap requireGestureRecognizerToFail:self.seekDoubleTap];
    self.speedLongPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(holdDoubleSpeed:)];
    self.speedLongPress.minimumPressDuration = 0.5;
    self.speedLongPress.delegate = self;
    [self addGestureRecognizer:self.speedLongPress];
    self.playerPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePlayerPan:)];
    self.playerPan.maximumNumberOfTouches = 1;
    self.playerPan.delegate = self;
    [self addGestureRecognizer:self.playerPan];
    [tap requireGestureRecognizerToFail:self.speedLongPress];
    [tap requireGestureRecognizerToFail:self.playerPan];
    [self.seekDoubleTap requireGestureRecognizerToFail:self.speedLongPress];
    [self.seekDoubleTap requireGestureRecognizerToFail:self.playerPan];
    self.titleBar = [[UIView alloc] init];
    self.titleBar.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.65];
    self.titleBar.hidden = YES;
    self.titleBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:self.titleBar];
    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.textColor = UIColor.whiteColor;
    self.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.titleLabel.numberOfLines = 2;
    self.titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.backButton = [self controlWithSymbol:@"chevron.backward" label:@"退出全屏" action:@selector(exitFullscreen)];
    self.backButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.backButton.hidden = YES;
    UIView *heading = [[UIView alloc] init];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    [heading addSubview:self.backButton];
    [heading addSubview:self.titleLabel];
    [self.titleBar addSubview:heading];
    self.playButton = [self controlWithSymbol:@"play.fill" label:@"播放" action:@selector(togglePlayback)];
    self.fullscreenButton = [self controlWithSymbol:@"arrow.up.left.and.arrow.down.right" label:@"全屏播放" action:@selector(toggleFullscreen)];
    self.speedButton = [BGMSourceSpeedButton buttonWithType:UIButtonTypeSystem];
    self.speedButton.tintColor = UIColor.whiteColor;
    UIButtonConfiguration *speedConfiguration = [UIButtonConfiguration plainButtonConfiguration];
    speedConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(0, 4, 0, 4);
    speedConfiguration.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *attributes) {
        NSMutableDictionary *result = [attributes mutableCopy];
        result[NSFontAttributeName] = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleCaption1]
            scaledFontForFont:[UIFont systemFontOfSize:13 weight:UIFontWeightMedium]];
        return result;
    };
    self.speedButton.configuration = speedConfiguration;
    self.speedButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.speedButton.accessibilityLabel = @"播放倍速";
    self.speedButton.showsMenuAsPrimaryAction = YES;
    self.speedButton.hidden = YES;
    [self.speedButton.heightAnchor constraintEqualToConstant:44].active = YES;
    self.speedMinimumWidth = [self.speedButton.widthAnchor constraintGreaterThanOrEqualToConstant:44];
    self.speedCollapsedWidth = [self.speedButton.widthAnchor constraintEqualToConstant:0];
    self.speedCollapsedWidth.active = YES;
    [self.speedButton setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    // Allow the hidden button's intrinsic content to collapse to zero in portrait.
    [self.speedButton setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    __weak typeof(self) weakSelf = self;
    self.speedButton.menuVisibilityChanged = ^(BOOL visible) {
        __strong typeof(weakSelf) self = weakSelf;
        self.speedMenuVisible = visible;
        [self showControls];
    };
    [self updateSpeedMenu];
    self.seekSlider = [[BGMSourceSeekBar alloc] initWithFrame:CGRectZero];
    self.seekSlider.accessibilityLabel = @"播放进度";
    [self.seekSlider.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [self.seekSlider addTarget:self action:@selector(beginSeeking) forControlEvents:UIControlEventTouchDown];
    [self.seekSlider addTarget:self action:@selector(previewSeek) forControlEvents:UIControlEventValueChanged];
    [self.seekSlider addTarget:self action:@selector(commitSeek) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [self.seekSlider addTarget:self action:@selector(cancelSeek) forControlEvents:UIControlEventTouchCancel];
    self.timeLabel = [[UILabel alloc] init];
    self.timeLabel.textColor = UIColor.whiteColor;
    self.timeLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightRegular];
    // Keep timestamps at their intrinsic width and give all remaining space to the scrubber.
    [self.timeLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.timeLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    self.timeLabel.isAccessibilityElement = NO;
    UIView *bar = [[UIView alloc] init];
    bar.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.7];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    self.controlBar = bar;
    [self addSubview:bar];
    for (UIView *control in @[self.playButton, self.seekSlider, self.timeLabel, self.speedButton, self.fullscreenButton]) {
        control.translatesAutoresizingMaskIntoConstraints = NO;
        [bar addSubview:control];
    }
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    self.spinner.color = UIColor.whiteColor;
    self.spinner.accessibilityLabel = @"正在缓冲";
    self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:self.spinner];
    self.speedFeedbackBox = [[UIView alloc] init];
    self.speedFeedbackBox.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.7];
    self.speedFeedbackBox.layer.cornerRadius = 6;
    self.speedFeedbackBox.clipsToBounds = YES;
    self.speedFeedbackBox.hidden = YES;
    self.speedFeedbackBox.userInteractionEnabled = NO;
    self.speedFeedbackBox.translatesAutoresizingMaskIntoConstraints = NO;
    self.speedFeedbackLabel = [[UILabel alloc] init];
    [self updateLongPressSpeedFeedbackText];
    self.speedFeedbackLabel.textColor = UIColor.whiteColor;
    self.speedFeedbackLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.speedFeedbackLabel.adjustsFontForContentSizeCategory = YES;
    self.speedFeedbackLabel.textAlignment = NSTextAlignmentCenter;
    self.speedFeedbackLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.speedFeedbackBox addSubview:self.speedFeedbackLabel];
    [self addSubview:self.speedFeedbackBox];
    self.gestureFeedbackBox = [[UIView alloc] init];
    self.gestureFeedbackBox.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.7];
    self.gestureFeedbackBox.layer.cornerRadius = 8;
    self.gestureFeedbackBox.clipsToBounds = YES;
    self.gestureFeedbackBox.hidden = YES;
    self.gestureFeedbackBox.userInteractionEnabled = NO;
    self.gestureFeedbackBox.translatesAutoresizingMaskIntoConstraints = NO;
    self.gestureFeedbackIcon = [[UIImageView alloc] init];
    self.gestureFeedbackIcon.tintColor = UIColor.whiteColor;
    self.gestureFeedbackIcon.contentMode = UIViewContentModeScaleAspectFit;
    self.gestureFeedbackIcon.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightMedium];
    [self.gestureFeedbackIcon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.gestureFeedbackIcon setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    self.gestureFeedbackLabel = [[UILabel alloc] init];
    self.gestureFeedbackLabel.textColor = UIColor.whiteColor;
    self.gestureFeedbackLabel.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleFootnote]
        scaledFontForFont:[UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium]];
    self.gestureFeedbackLabel.adjustsFontForContentSizeCategory = YES;
    self.gestureFeedbackLabel.textAlignment = NSTextAlignmentCenter;
    UIStackView *gestureHeader = [[UIStackView alloc] initWithArrangedSubviews:@[self.gestureFeedbackIcon, self.gestureFeedbackLabel]];
    gestureHeader.axis = UILayoutConstraintAxisHorizontal;
    gestureHeader.alignment = UIStackViewAlignmentCenter;
    gestureHeader.spacing = 6;
    self.gestureFeedbackProgress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.gestureFeedbackProgress.progressTintColor = UIColor.whiteColor;
    self.gestureFeedbackProgress.trackTintColor = [UIColor.whiteColor colorWithAlphaComponent:0.3];
    UIStackView *gestureStack = [[UIStackView alloc] initWithArrangedSubviews:@[gestureHeader, self.gestureFeedbackProgress]];
    gestureStack.axis = UILayoutConstraintAxisVertical;
    gestureStack.alignment = UIStackViewAlignmentCenter;
    gestureStack.spacing = 6;
    gestureStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.gestureFeedbackBox addSubview:gestureStack];
    [self addSubview:self.gestureFeedbackBox];
    NSLayoutConstraint *gestureProgressWidth = [self.gestureFeedbackProgress.widthAnchor constraintEqualToConstant:124];
    gestureProgressWidth.priority = UILayoutPriorityDefaultHigh;
    self.backwardFeedback = [self makeDoubleTapFeedbackForForward:NO];
    self.forwardFeedback = [self makeDoubleTapFeedbackForForward:YES];
    [self configureStatusOverlay];
    UILayoutGuide *safe = self.safeAreaLayoutGuide;
    self.controlsTopPadding = [self.playButton.topAnchor constraintEqualToAnchor:bar.topAnchor];
    self.controlsBottomPadding = [self.playButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor];
    self.titleLeadingPadding = [self.titleLabel.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [self.titleBar.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.titleBar.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.titleBar.topAnchor constraintEqualToAnchor:self.topAnchor],
        [heading.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [heading.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [heading.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [heading.bottomAnchor constraintEqualToAnchor:self.titleBar.bottomAnchor],
        [heading.heightAnchor constraintGreaterThanOrEqualToConstant:44],
        [self.backButton.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [self.backButton.centerYAnchor constraintEqualToAnchor:heading.centerYAnchor],
        self.titleLeadingPadding,
        [self.titleLabel.trailingAnchor constraintEqualToAnchor:heading.trailingAnchor],
        [self.titleLabel.topAnchor constraintEqualToAnchor:heading.topAnchor],
        [self.titleLabel.bottomAnchor constraintEqualToAnchor:heading.bottomAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [self.playButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:4],
        self.controlsTopPadding,
        self.controlsBottomPadding,
        [self.fullscreenButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-4],
        [self.fullscreenButton.centerYAnchor constraintEqualToAnchor:self.playButton.centerYAnchor],
        [self.speedButton.trailingAnchor constraintEqualToAnchor:self.fullscreenButton.leadingAnchor],
        [self.speedButton.centerYAnchor constraintEqualToAnchor:self.playButton.centerYAnchor],
        [self.timeLabel.trailingAnchor constraintEqualToAnchor:self.speedButton.leadingAnchor],
        [self.timeLabel.centerYAnchor constraintEqualToAnchor:self.playButton.centerYAnchor],
        [self.seekSlider.leadingAnchor constraintEqualToAnchor:self.playButton.trailingAnchor],
        [self.seekSlider.trailingAnchor constraintEqualToAnchor:self.timeLabel.leadingAnchor constant:-6],
        [self.seekSlider.centerYAnchor constraintEqualToAnchor:self.playButton.centerYAnchor],
        [self.seekSlider.heightAnchor constraintEqualToConstant:44],
        [self.spinner.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [self.spinner.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.speedFeedbackBox.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.speedFeedbackBox.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
        [self.speedFeedbackBox.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:12],
        [self.speedFeedbackBox.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-12],
        [self.speedFeedbackLabel.topAnchor constraintEqualToAnchor:self.speedFeedbackBox.topAnchor constant:6],
        [self.speedFeedbackLabel.bottomAnchor constraintEqualToAnchor:self.speedFeedbackBox.bottomAnchor constant:-6],
        [self.speedFeedbackLabel.leadingAnchor constraintEqualToAnchor:self.speedFeedbackBox.leadingAnchor constant:12],
        [self.speedFeedbackLabel.trailingAnchor constraintEqualToAnchor:self.speedFeedbackBox.trailingAnchor constant:-12],
        [self.gestureFeedbackBox.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.gestureFeedbackBox.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [self.gestureFeedbackBox.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:16],
        [self.gestureFeedbackBox.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-16],
        [gestureStack.topAnchor constraintEqualToAnchor:self.gestureFeedbackBox.topAnchor constant:10],
        [gestureStack.bottomAnchor constraintEqualToAnchor:self.gestureFeedbackBox.bottomAnchor constant:-10],
        [gestureStack.leadingAnchor constraintEqualToAnchor:self.gestureFeedbackBox.leadingAnchor constant:14],
        [gestureStack.trailingAnchor constraintEqualToAnchor:self.gestureFeedbackBox.trailingAnchor constant:-14],
        gestureProgressWidth
    ]];
    [self updateControlsForFullscreen:NO];
    [self refreshControls];
}

- (UIView *)makeDoubleTapFeedbackForForward:(BOOL)forward {
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:36 weight:UIImageSymbolWeightSemibold];
    UIImage *image = [UIImage systemImageNamed:forward ? @"forward.fill" : @"backward.fill" withConfiguration:configuration];
    UIImageView *icon = [[UIImageView alloc] initWithImage:image];
    icon.semanticContentAttribute = UISemanticContentAttributePlayback;
    icon.tintColor = UIColor.whiteColor;
    UILabel *label = [[UILabel alloc] init];
    label.text = [NSString stringWithFormat:@"%.0fs", self.doubleTapSeekInterval];
    label.textColor = UIColor.whiteColor;
    label.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    if (forward) self.forwardFeedbackLabel = label;
    else self.backwardFeedbackLabel = label;
    UIStackView *feedback = [[UIStackView alloc] initWithArrangedSubviews:@[icon, label]];
    feedback.axis = UILayoutConstraintAxisVertical;
    feedback.alignment = UIStackViewAlignmentCenter;
    feedback.spacing = 4;
    feedback.layoutMarginsRelativeArrangement = YES;
    feedback.layoutMargins = UIEdgeInsetsMake(10, 14, 10, 14);
    feedback.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.7];
    feedback.layer.cornerRadius = 8;
    feedback.userInteractionEnabled = NO;
    feedback.hidden = YES;
    feedback.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:feedback];
    NSLayoutDimension *offsetFromLeft = [self.leftAnchor anchorWithOffsetToAnchor:feedback.centerXAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [offsetFromLeft constraintEqualToAnchor:self.widthAnchor multiplier:forward ? 0.75 : 0.25],
        [feedback.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
    ]];
    return feedback;
}

- (BOOL)isLandscapeLayout {
    // Fullscreen is always landscape; inline on iPhone is always portrait even
    // while a fullscreen dismissal transition is still settling the scene orientation.
    if (self.fullscreenLayout) return YES;
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) return NO;
    return UIInterfaceOrientationIsLandscape(self.window.windowScene.interfaceOrientation);
}

- (void)updateOrientationLayout {
    BOOL landscape = [self isLandscapeLayout];
    BOOL shouldHideTitleBar = !landscape || self.controlBar.hidden || !self.statusOverlay.hidden || self.temporaryDoubleSpeed;
    CGFloat statusImageSize = landscape ? 172 : 124;
    BOOL needsUpdate = self.speedButton.hidden != !landscape
        || self.titleBar.hidden != shouldHideTitleBar
        || self.statusImageWidth.constant != statusImageSize
        || self.statusImageHeight.constant != statusImageSize;
    if (!needsUpdate) return;
    self.titleBar.hidden = shouldHideTitleBar;
    self.titleLabel.font = [UIFont preferredFontForTextStyle:landscape ? UIFontTextStyleSubheadline : UIFontTextStyleFootnote];
    self.statusImageWidth.constant = statusImageSize;
    self.statusImageHeight.constant = statusImageSize;
    self.speedMinimumWidth.active = NO;
    self.speedCollapsedWidth.active = NO;
    self.speedButton.hidden = !landscape;
    if (landscape) self.speedMinimumWidth.active = YES;
    else {
        [self.speedButton.contextMenuInteraction dismissMenu];
        self.speedCollapsedWidth.active = YES;
    }
    [self.statusOverlay setNeedsLayout];
    [self.controlBar setNeedsLayout];
    [self.titleBar setNeedsLayout];
}

- (void)updateControlsForFullscreen:(BOOL)fullscreen {
    self.fullscreenLayout = fullscreen;
    self.controlsTopPadding.constant = fullscreen ? 4 : 0;
    self.controlsBottomPadding.constant = fullscreen ? -4 : 0;
    UIImageSymbolConfiguration *symbols = [UIImageSymbolConfiguration configurationWithPointSize:fullscreen ? 17 : 14 weight:UIImageSymbolWeightRegular];
    [self.playButton setPreferredSymbolConfiguration:symbols forImageInState:UIControlStateNormal];
    [self.fullscreenButton setPreferredSymbolConfiguration:symbols forImageInState:UIControlStateNormal];
    self.titleLeadingPadding.constant = fullscreen ? 44 : 0;
    self.backButton.hidden = !fullscreen;
    [self updateOrientationLayout];
    [self setNeedsLayout];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) {
        [self endTemporaryDoubleSpeed];
        [self cancelPlayerPanGesture];
        return;
    }
    [self updateOrientationLayout];
    [self setNeedsLayout];
    UINavigationController *navigation = [self owningViewController].navigationController;
    UIGestureRecognizer *pop = navigation.interactivePopGestureRecognizer;
    if (pop && self.navigationPopGesture != pop) {
        [pop requireGestureRecognizerToFail:self.seekSlider.scrubPan];
        [pop requireGestureRecognizerToFail:self.playerPan];
        self.navigationPopGesture = pop;
    }
    if (@available(iOS 26.0, *)) {
        UIGestureRecognizer *contentPop = navigation.interactiveContentPopGestureRecognizer;
        if (contentPop && self.navigationContentPopGesture != contentPop) {
            [contentPop requireGestureRecognizerToFail:self.seekSlider.scrubPan];
            [contentPop requireGestureRecognizerToFail:self.playerPan];
            self.navigationContentPopGesture = contentPop;
        }
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self updateOrientationLayout];
}

- (void)layoutSubviews {
    [self updateOrientationLayout];
    [super layoutSubviews];
}

- (void)updateSpeedMenu {
    NSString *value = [NSString stringWithFormat:@"%g 倍", self.selectedPlaybackRate];
    [self.speedButton setTitle:value forState:UIControlStateNormal];
    self.speedButton.accessibilityValue = value;
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSNumber *rate in @[@0.5f, @0.75f, @1.0f, @1.25f, @1.5f, @2.0f]) {
        UIAction *action = [UIAction actionWithTitle:[NSString stringWithFormat:@"%g 倍", rate.floatValue]
            image:nil identifier:nil handler:^(__kindof UIAction *action) {
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                self.selectedPlaybackRate = rate.floatValue;
                [self applyPlaybackRate];
                [self updateSpeedMenu];
                [self showControls];
            }];
        action.state = self.selectedPlaybackRate == rate.floatValue ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    self.speedButton.menu = [UIMenu menuWithTitle:@"播放倍速" children:actions];
}

- (void)setLongPressPlaybackRate:(float)longPressPlaybackRate {
    _longPressPlaybackRate = (isfinite(longPressPlaybackRate) && longPressPlaybackRate > 0)
        ? longPressPlaybackRate
        : BGMDefaultLongPressPlaybackRate;
    [self updateLongPressSpeedFeedbackText];
    if (self.temporaryDoubleSpeed) [self applyPlaybackRate];
}

- (void)setDoubleTapSeekInterval:(NSTimeInterval)doubleTapSeekInterval {
    _doubleTapSeekInterval = (isfinite(doubleTapSeekInterval) && doubleTapSeekInterval > 0)
        ? doubleTapSeekInterval
        : BGMDefaultDoubleTapSeekInterval;
    [self updateDoubleTapFeedbackText];
}

- (void)updateLongPressSpeedFeedbackText {
    self.speedFeedbackLabel.text = [NSString stringWithFormat:@"正在 %g 倍速快进", self.longPressPlaybackRate];
}

- (void)updateDoubleTapFeedbackText {
    NSString *text = [NSString stringWithFormat:@"%.0fs", self.doubleTapSeekInterval];
    self.backwardFeedbackLabel.text = text;
    self.forwardFeedbackLabel.text = text;
}

- (void)applyPlaybackRate {
    FSPlayer *player = self.player;
    if (!player) return;
    float rate = self.temporaryDoubleSpeed ? self.longPressPlaybackRate : self.selectedPlaybackRate;
    [self logPlaybackEvent:[NSString stringWithFormat:@"playbackRate begin rate=%.2f", rate]];
    NSTimeInterval startedAt = BGMPlayerClock();
    player.playbackRate = rate;
    [self logPlaybackEvent:[NSString stringWithFormat:@"playbackRate end duration=%.3fms", (BGMPlayerClock() - startedAt) * 1000]];
}

- (void)holdDoubleSpeed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [self hideGestureFeedback];
        self.temporaryDoubleSpeed = YES;
        [self applyPlaybackRate];
        [self hideControls];
        self.speedFeedbackBox.hidden = NO;
    } else if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled
        || gesture.state == UIGestureRecognizerStateFailed) {
        [self endTemporaryDoubleSpeed];
    }
}

- (void)endTemporaryDoubleSpeed {
    if (!self.temporaryDoubleSpeed) return;
    self.temporaryDoubleSpeed = NO;
    self.speedFeedbackBox.hidden = YES;
    [self applyPlaybackRate];
    if (UIAccessibilityIsVoiceOverRunning()) [self showControls];
}

- (UISlider *)findSliderInView:(UIView *)view {
    if ([view isKindOfClass:UISlider.class]) return (UISlider *)view;
    for (UIView *subview in view.subviews) {
        UISlider *slider = [self findSliderInView:subview];
        if (slider) return slider;
    }
    return nil;
}

- (UISlider *)ensureVolumeSlider {
    if (!self.volumeView) {
        MPVolumeView *volumeView = [[MPVolumeView alloc] initWithFrame:CGRectMake(-2000, -2000, 100, 40)];
        volumeView.alpha = 0.01;
        volumeView.hidden = YES;
        volumeView.userInteractionEnabled = NO;
        volumeView.accessibilityElementsHidden = YES;
        self.volumeView = volumeView;
        [self insertSubview:volumeView atIndex:0];
    }
    if (!self.volumeSlider) {
        self.volumeSlider = [self findSliderInView:self.volumeView];
    }
    return self.volumeSlider;
}

- (void)scheduleVolumeViewHide {
    [self.volumeViewHideTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.volumeViewHideTimer = [NSTimer timerWithTimeInterval:0.4 repeats:NO block:^(NSTimer *timer) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.volumeViewHideTimer = nil;
        if (self.activePanMode != BGMPlayerPanModeVolume) self.volumeView.hidden = YES;
    }];
    [NSRunLoop.mainRunLoop addTimer:self.volumeViewHideTimer forMode:NSRunLoopCommonModes];
}

- (void)showGestureFeedbackWithSymbol:(NSString *)symbol text:(NSString *)text progress:(float)progress {
    self.gestureFeedbackIcon.image = [UIImage systemImageNamed:symbol];
    self.gestureFeedbackLabel.text = text;
    self.gestureFeedbackProgress.progress = isfinite(progress) ? fmaxf(0, fminf(1, progress)) : 0;
    self.gestureFeedbackBox.hidden = NO;
}

- (void)showGestureFeedbackForBrightness:(CGFloat)value {
    float clamped = (float)fmax(0.0, fmin(1.0, value));
    NSString *text = [NSString stringWithFormat:@"亮度 %d%%", (int)lroundf(clamped * 100)];
    [self showGestureFeedbackWithSymbol:@"sun.max.fill" text:text progress:clamped];
}

- (void)showGestureFeedbackForVolume:(float)value {
    float clamped = fmaxf(0, fminf(1, value));
    NSString *symbol = clamped <= 0.001f ? @"speaker.slash.fill"
        : (clamped < 0.34f ? @"speaker.wave.1.fill"
        : (clamped < 0.67f ? @"speaker.wave.2.fill" : @"speaker.wave.3.fill"));
    NSString *text = [NSString stringWithFormat:@"音量 %d%%", (int)lroundf(clamped * 100)];
    [self showGestureFeedbackWithSymbol:symbol text:text progress:clamped];
}

- (void)showGestureFeedbackForSeekTarget:(NSTimeInterval)target duration:(NSTimeInterval)duration delta:(NSTimeInterval)delta {
    float progress = duration > 0 ? (float)(target / duration) : 0;
    NSString *symbol = delta < 0 ? @"backward.fill" : @"forward.fill";
    NSString *text = [NSString stringWithFormat:@"%@ / %@", BGMTimeString(target), BGMTimeString(duration)];
    [self showGestureFeedbackWithSymbol:symbol text:text progress:progress];
}

- (void)hideGestureFeedback {
    [self.gestureFeedbackTimer invalidate];
    self.gestureFeedbackTimer = nil;
    self.gestureFeedbackBox.hidden = YES;
    self.backwardFeedback.hidden = YES;
    self.forwardFeedback.hidden = YES;
}

- (void)scheduleGestureFeedbackHideAfter:(NSTimeInterval)delay {
    [self.gestureFeedbackTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.gestureFeedbackTimer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self.activePanMode == BGMPlayerPanModeNone) [self hideGestureFeedback];
    }];
    [NSRunLoop.mainRunLoop addTimer:self.gestureFeedbackTimer forMode:NSRunLoopCommonModes];
}

- (BOOL)seekToTime:(NSTimeInterval)target {
    NSTimeInterval duration = self.player.duration;
    if (!self.player.isPreparedToPlay || !isfinite(duration) || duration <= 0 || !isfinite(target)) return NO;
    self.player.currentPlaybackTime = MAX(0, MIN(target, duration - 0.1));
    self.finished = NO;
    NSUInteger generation = self.playbackGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && self.player && self.playbackGeneration == generation) {
            [self sampleAmbientFrameForce:YES];
        }
    });
    return YES;
}

- (void)handleSeekDoubleTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateRecognized) return;
    BOOL forward = [tap locationInView:self].x >= CGRectGetMidX(self.bounds);
    NSTimeInterval delta = forward ? self.doubleTapSeekInterval : -self.doubleTapSeekInterval;
    if (![self seekToTime:self.player.currentPlaybackTime + delta]) return;
    [self refreshProgress];
    [self hideGestureFeedback];
    UIView *feedback = forward ? self.forwardFeedback : self.backwardFeedback;
    feedback.hidden = NO;
    [self scheduleGestureFeedbackHideAfter:0.6];
}

- (void)handlePlayerPan:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self hideGestureFeedback];
        CGPoint velocity = [pan velocityInView:self];
        CGPoint translation = [pan translationInView:self];
        CGPoint location = [pan locationInView:self];
        BOOL horizontal = (velocity.x != 0 || velocity.y != 0)
            ? (fabs(velocity.x) >= fabs(velocity.y))
            : (fabs(translation.x) >= fabs(translation.y));
        if (horizontal) {
            NSTimeInterval duration = self.player.duration;
            if (!self.player.isPreparedToPlay || !isfinite(duration) || duration <= 0) {
                self.activePanMode = BGMPlayerPanModeNone;
                return;
            }
            NSTimeInterval current = self.player.currentPlaybackTime;
            self.activePanMode = BGMPlayerPanModeSeek;
            self.panStartTime = isfinite(current) ? fmax(0.0, fmin(duration, current)) : 0.0;
            self.panTargetTime = self.panStartTime;
            self.panSeeking = YES;
            self.seeking = YES;
            [self.controlsTimer invalidate];
            self.controlsTimer = nil;
            [self showGestureFeedbackForSeekTarget:self.panTargetTime duration:duration delta:0];
        } else {
            CGFloat startX = location.x - translation.x;
            if (startX < CGRectGetMidX(self.bounds)) {
                UIScreen *screen = self.window.windowScene.screen;
                if (!screen) {
                    self.activePanMode = BGMPlayerPanModeNone;
                    return;
                }
                self.activePanMode = BGMPlayerPanModeBrightness;
                self.panStartValue = screen.brightness;
                [self showGestureFeedbackForBrightness:self.panStartValue];
            } else {
                self.activePanMode = BGMPlayerPanModeVolume;
                [self.volumeViewHideTimer invalidate];
                self.volumeViewHideTimer = nil;
                [self ensureVolumeSlider];
                self.volumeView.hidden = NO;
                self.panStartValue = AVAudioSession.sharedInstance.outputVolume;
                [self showGestureFeedbackForVolume:(float)self.panStartValue];
            }
        }
        [pan setTranslation:CGPointZero inView:self];
        return;
    }
    if (self.activePanMode == BGMPlayerPanModeNone) return;
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint translation = [pan translationInView:self];
        switch (self.activePanMode) {
            case BGMPlayerPanModeBrightness: {
                UIScreen *screen = self.window.windowScene.screen;
                if (!screen) break;
                CGFloat span = MAX(150.0, CGRectGetHeight(self.bounds) * 0.7);
                CGFloat value = fmax(0.0, fmin(1.0, self.panStartValue - translation.y / span));
                screen.brightness = value;
                [self showGestureFeedbackForBrightness:value];
                break;
            }
            case BGMPlayerPanModeVolume: {
                CGFloat span = MAX(150.0, CGRectGetHeight(self.bounds) * 0.7);
                float value = (float)fmax(0.0, fmin(1.0, self.panStartValue - translation.y / span));
                UISlider *slider = [self ensureVolumeSlider];
                [slider setValue:value animated:NO];
                [self showGestureFeedbackForVolume:value];
                break;
            }
            case BGMPlayerPanModeSeek: {
                NSTimeInterval duration = self.player.duration;
                if (!self.player.isPreparedToPlay || !isfinite(duration) || duration <= 0) {
                    [self cancelPlayerPanGesture];
                    return;
                }
                BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
                CGFloat horizontalDelta = rtl ? -translation.x : translation.x;
                NSTimeInterval seekRange = MIN(duration, 180.0);
                CGFloat width = MAX(1.0, CGRectGetWidth(self.bounds));
                NSTimeInterval delta = (horizontalDelta / width) * seekRange;
                NSTimeInterval target = fmax(0.0, fmin(duration, self.panStartTime + delta));
                self.panTargetTime = target;
                self.seekSlider.value = (float)(target / duration);
                self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@", BGMTimeString(target), BGMTimeString(duration)];
                self.seekSlider.accessibilityValue = self.timeLabel.text;
                [self showGestureFeedbackForSeekTarget:target duration:duration delta:(target - self.panStartTime)];
                break;
            }
            case BGMPlayerPanModeNone:
                break;
        }
        return;
    }
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled
        || pan.state == UIGestureRecognizerStateFailed) {
        BOOL ended = pan.state == UIGestureRecognizerStateEnded;
        BGMPlayerPanMode mode = self.activePanMode;
        self.activePanMode = BGMPlayerPanModeNone;
        if (mode == BGMPlayerPanModeVolume) {
            if (ended) [self.volumeSlider sendActionsForControlEvents:UIControlEventTouchUpInside];
            [self scheduleVolumeViewHide];
        } else if (mode == BGMPlayerPanModeSeek) {
            if (ended) [self seekToTime:self.panTargetTime];
            self.panSeeking = NO;
            self.seeking = NO;
            [self scheduleControlsHide];
            [self refreshProgress];
        }
        if (ended) [self scheduleGestureFeedbackHideAfter:0.35];
        else [self hideGestureFeedback];
    }
}

- (void)cancelPlayerPanGesture {
    BOOL hadActivePan = self.activePanMode != BGMPlayerPanModeNone || self.panSeeking;
    if (self.panSeeking) {
        self.panSeeking = NO;
        self.seeking = NO;
    }
    self.activePanMode = BGMPlayerPanModeNone;
    [self hideGestureFeedback];
    [self.volumeViewHideTimer invalidate];
    self.volumeViewHideTimer = nil;
    self.volumeView.hidden = YES;
    if (self.playerPan.state == UIGestureRecognizerStateBegan || self.playerPan.state == UIGestureRecognizerStateChanged) {
        self.playerPan.enabled = NO;
        self.playerPan.enabled = YES;
    }
    if (hadActivePan) {
        [self scheduleControlsHide];
        [self refreshProgress];
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == self.speedLongPress) {
        return self.player.isPreparedToPlay && self.player.isPlaying && self.wantsPlayback && !self.finished
            && self.playerVisible && self.appActive && !self.audioInterrupted && !self.fullscreenCovered
            && !self.fullscreenTransition && !self.seeking && self.activePanMode == BGMPlayerPanModeNone
            && self.statusOverlay.hidden;
    }
    if (gestureRecognizer == self.playerPan || gestureRecognizer == self.seekDoubleTap) {
        if (!self.player || !self.playerVisible || !self.appActive || self.fullscreenCovered
            || self.fullscreenTransition || self.temporaryDoubleSpeed || self.speedMenuVisible
            || self.seeking || !self.statusOverlay.hidden) {
            return NO;
        }
        if (gestureRecognizer == self.seekDoubleTap) {
            return !self.audioInterrupted && self.activePanMode == BGMPlayerPanModeNone && self.player.isPreparedToPlay;
        }
        CGPoint velocity = [self.playerPan velocityInView:self];
        CGPoint translation = [self.playerPan translationInView:self];
        CGPoint location = [self.playerPan locationInView:self];
        BOOL horizontal = (velocity.x != 0 || velocity.y != 0)
            ? (fabs(velocity.x) >= fabs(velocity.y))
            : (fabs(translation.x) >= fabs(translation.y));
        if (horizontal) {
            // Preserve navigation edge-back swipe when inline in portrait.
            BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
            CGFloat startX = location.x - translation.x;
            CGFloat leadingDistance = rtl ? (CGRectGetWidth(self.bounds) - startX) : startX;
            CGFloat horizontalDelta = velocity.x != 0 ? velocity.x : translation.x;
            BOOL movingAwayFromLeadingEdge = rtl ? (horizontalDelta < 0) : (horizontalDelta > 0);
            if (!self.fullscreenController && leadingDistance < 24 && movingAwayFromLeadingEdge) {
                return NO;
            }
            NSTimeInterval duration = self.player.duration;
            return self.player.isPreparedToPlay && isfinite(duration) && duration > 0;
        }
        return YES;
    }
    return YES;
}

- (void)configureStatusOverlay {
    self.statusOverlay = [[UIView alloc] init];
    self.statusOverlay.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.65];
    self.statusOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusOverlay.hidden = YES;
    [self addSubview:self.statusOverlay];
    self.statusImageView = [[UIImageView alloc] init];
    self.statusImageView.contentMode = UIViewContentModeScaleAspectFit;
    self.statusImageView.clipsToBounds = YES;
    self.statusImageView.hidden = YES;
    self.statusImageView.isAccessibilityElement = NO;
    self.statusImageView.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusImageWidth = [self.statusImageView.widthAnchor constraintEqualToConstant:124];
    self.statusImageHeight = [self.statusImageView.heightAnchor constraintEqualToConstant:124];
    // Stay below UIStackView's required hiding constraint while still overriding the image's intrinsic size.
    self.statusImageWidth.priority = UILayoutPriorityRequired - 1;
    self.statusImageHeight.priority = UILayoutPriorityRequired - 1;
    self.statusImageWidth.active = YES;
    self.statusImageHeight.active = YES;
    self.statusSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.statusSpinner.color = UIColor.whiteColor;
    self.statusSpinner.isAccessibilityElement = NO;
    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.textColor = UIColor.whiteColor;
    self.statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.statusLabel.adjustsFontForContentSizeCategory = YES;
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.retryButton setTitle:@"重试" forState:UIControlStateNormal];
    [self.retryButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.retryButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.retryButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    NSLayoutConstraint *retryMinWidth = [self.retryButton.widthAnchor constraintGreaterThanOrEqualToConstant:60];
    NSLayoutConstraint *retryMinHeight = [self.retryButton.heightAnchor constraintGreaterThanOrEqualToConstant:44];
    retryMinWidth.priority = UILayoutPriorityRequired - 1;
    retryMinHeight.priority = UILayoutPriorityRequired - 1;
    retryMinWidth.active = YES;
    retryMinHeight.active = YES;
    [self.retryButton addTarget:self action:@selector(retryStatus) forControlEvents:UIControlEventTouchUpInside];
    self.browserButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.browserButton setTitle:@"使用浏览器" forState:UIControlStateNormal];
    [self.browserButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.browserButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.browserButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.browserButton.hidden = YES;
    NSLayoutConstraint *browserMinWidth = [self.browserButton.widthAnchor constraintGreaterThanOrEqualToConstant:60];
    NSLayoutConstraint *browserMinHeight = [self.browserButton.heightAnchor constraintGreaterThanOrEqualToConstant:44];
    browserMinWidth.priority = UILayoutPriorityRequired - 1;
    browserMinHeight.priority = UILayoutPriorityRequired - 1;
    browserMinWidth.active = YES;
    browserMinHeight.active = YES;
    [self.browserButton addTarget:self action:@selector(openStatusInBrowser) forControlEvents:UIControlEventTouchUpInside];
    self.statusActionRow = [[UIStackView alloc] initWithArrangedSubviews:@[self.retryButton, self.browserButton]];
    self.statusActionRow.axis = UILayoutConstraintAxisHorizontal;
    self.statusActionRow.alignment = UIStackViewAlignmentCenter;
    self.statusActionRow.spacing = 10;
    self.statusActionRow.hidden = YES;
    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[self.statusImageView, self.statusSpinner, self.statusLabel, self.statusActionRow]];
    content.axis = UILayoutConstraintAxisVertical;
    content.alignment = UIStackViewAlignmentCenter;
    content.spacing = 6;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    // Long error messages and accessibility text can scroll within the video instead of pushing the episode grid.
    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.statusOverlay addSubview:scroll];
    UIView *body = [[UIView alloc] init];
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:body];
    [body addSubview:content];
    NSLayoutConstraint *height = [body.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor];
    height.priority = UILayoutPriorityDefaultLow;
    [NSLayoutConstraint activateConstraints:@[
        [self.statusOverlay.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.statusOverlay.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.statusOverlay.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.statusOverlay.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.statusOverlay.safeAreaLayoutGuide.leadingAnchor constant:16],
        [scroll.trailingAnchor constraintEqualToAnchor:self.statusOverlay.safeAreaLayoutGuide.trailingAnchor constant:-16],
        [scroll.topAnchor constraintEqualToAnchor:self.statusOverlay.safeAreaLayoutGuide.topAnchor constant:4],
        [scroll.bottomAnchor constraintEqualToAnchor:self.statusOverlay.safeAreaLayoutGuide.bottomAnchor constant:-4],
        [body.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [body.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [body.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [body.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [body.heightAnchor constraintGreaterThanOrEqualToAnchor:scroll.frameLayoutGuide.heightAnchor],
        [content.leadingAnchor constraintEqualToAnchor:body.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:body.trailingAnchor],
        [content.topAnchor constraintGreaterThanOrEqualToAnchor:body.topAnchor],
        [content.bottomAnchor constraintLessThanOrEqualToAnchor:body.bottomAnchor],
        [content.centerYAnchor constraintEqualToAnchor:body.centerYAnchor],
        height
    ]];
}

- (void)setStatus:(NSString *)message image:(UIImage *)image loading:(BOOL)loading canRetry:(BOOL)canRetry canOpenInBrowser:(BOOL)canOpenInBrowser {
    BOOL visible = message.length > 0 || image != nil;
    BOOL changed = ![self.statusLabel.text isEqualToString:message];
    [self updateOrientationLayout];
    self.statusLabel.text = message;
    self.statusLabel.hidden = message.length == 0;
    self.statusImageView.image = image;
    self.statusImageView.hidden = image == nil;
    self.statusOverlay.hidden = !visible;
    if (visible) {
        [self endTemporaryDoubleSpeed];
        [self cancelPlayerPanGesture];
    }
    self.retryButton.hidden = !canRetry;
    self.browserButton.hidden = !canOpenInBrowser;
    self.statusActionRow.hidden = !canRetry && !canOpenInBrowser;
    if (loading && visible) [self.statusSpinner startAnimating]; else [self.statusSpinner stopAnimating];
    [self refreshControls];
    [self showControls];
    if (changed && message.length) UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, message);
}

- (void)retryStatus { if (self.retryHandler) self.retryHandler(); }
- (void)openStatusInBrowser { if (self.openInBrowserHandler) self.openInBrowserHandler(); }

- (FSOptions *)optionsForURL:(NSURL *)URL headers:(NSDictionary<NSString *, NSString *> *)headers cookies:(NSArray<NSHTTPCookie *> *)cookies {
    FSOptions *options = [FSOptions optionsByDefault];
    // The host owns audio/lifecycle policy so invisible or manually paused media never resumes itself.
    options.automaticallySetupAudioSession = NO;
    options.pictureInPictureEnabled = YES;
    NSMutableDictionary<NSString *, NSString *> *fields = [NSMutableDictionary dictionary];
    for (NSString *name in headers) {
        NSString *value = headers[name];
        if (![name isKindOfClass:NSString.class] || ![value isKindOfClass:NSString.class] || !BGMValidHeaderName(name) || !BGMValidHeaderValue(value)) return nil;
        if (fields[name.lowercaseString]) return nil;
        fields[name.lowercaseString] = value;
    }
    if (!fields[@"cookie"]) {
        NSMutableArray<NSHTTPCookie *> *matching = [NSMutableArray array];
        for (NSHTTPCookie *cookie in cookies) if (BGMCookieMatchesURL(cookie, URL)) [matching addObject:cookie];
        [matching sortUsingComparator:^NSComparisonResult(NSHTTPCookie *first, NSHTTPCookie *second) {
            if (first.path.length == second.path.length) return NSOrderedSame;
            return first.path.length > second.path.length ? NSOrderedAscending : NSOrderedDescending;
        }];
        NSString *cookieHeader = [NSHTTPCookie requestHeaderFieldsWithCookies:matching][@"Cookie"];
        if (cookieHeader.length) fields[@"cookie"] = cookieHeader;
    }
    if (fields[@"user-agent"]) [options setFormatOptionValue:fields[@"user-agent"] forKey:@"user_agent"];
    if (fields[@"referer"]) [options setFormatOptionValue:fields[@"referer"] forKey:@"referer"];
    NSMutableString *headerBlock = [NSMutableString string];
    for (NSString *name in [fields.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if ([name isEqualToString:@"user-agent"] || [name isEqualToString:@"referer"]) continue;
        [headerBlock appendFormat:@"%@: %@\r\n", name, fields[name]];
    }
    if (headerBlock.length) [options setFormatOptionValue:headerBlock forKey:@"headers"];
    return options;
}

- (void)playURL:(NSURL *)URL headers:(NSDictionary<NSString *,NSString *> *)headers cookies:(NSArray<NSHTTPCookie *> *)cookies title:(NSString *)title {
    BGMInstallPlayerLogging();
    NSString *traceID = NSUUID.UUID.UUIDString;
    NSTimeInterval traceStartedAt = BGMPlayerClock();
    BGMPlayerTrace(traceID, traceStartedAt, @"playURL begin");
    [self clearPlayer];
    self.playbackTraceID = traceID;
    self.playbackTraceStartedAt = traceStartedAt;
    [self logPlaybackEvent:@"previous player cleanup returned"];
    self.titleLabel.text = title;
    self.finished = NO;
    self.seeking = NO;
    self.audioInterrupted = NO;
    self.wantsPlayback = YES;
    FSOptions *options = [self optionsForURL:URL headers:headers cookies:cookies];
    if (!options) {
        [self logPlaybackEvent:@"playURL rejected invalid headers"];
        self.wantsPlayback = NO;
        NSUInteger generation = self.playbackGeneration;
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self && self.playbackGeneration == generation && self.failureHandler) self.failureHandler(@"视频请求头格式无效", @"INVALID_HEADERS");
        });
        [self refreshControls];
        return;
    }
    [self logPlaybackEvent:@"FSPlayer init begin"];
    NSTimeInterval startedAt = BGMPlayerClock();
    self.player = [[FSPlayer alloc] initWithContent:URL.isFileURL ? URL.path : URL.absoluteString options:options];
    [self logPlaybackEvent:[NSString stringWithFormat:@"FSPlayer init end duration=%.3fms success=%d",
        (BGMPlayerClock() - startedAt) * 1000, self.player != nil]];
    if (!self.player) {
        self.wantsPlayback = NO;
        NSUInteger generation = self.playbackGeneration;
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self && self.playbackGeneration == generation && self.failureHandler) self.failureHandler(@"无法创建视频播放器，请重试", @"PLAYER_INIT");
        });
        [self refreshControls];
        return;
    }
    self.player.scalingMode = FSScalingModeAspectFit;
    self.player.shouldAutoplay = NO;
    // Public pause clears the engine's automatic foreground-resume intent. Keep
    // lifecycle policy here, including recovery for players paused before backgrounding.
    [self.player autoResumeOnForeground:NO];
    [self applyPlaybackRate];
    UIView *surface = self.player.view;
    surface.frame = self.renderContainer.bounds;
    surface.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.renderContainer addSubview:surface];
    [self observePlayer:self.player];
    [self.spinner startAnimating];
    [self logPlaybackEvent:@"prepareToPlay begin"];
    startedAt = BGMPlayerClock();
    [self.player prepareToPlay];
    [self logPlaybackEvent:[NSString stringWithFormat:@"prepareToPlay returned duration=%.3fms (preparation is asynchronous)",
        (BGMPlayerClock() - startedAt) * 1000]];
    [self showControls];
    [self refreshControls];
    [self logPlaybackEvent:@"playURL returned"];
}

- (void)logPlaybackEvent:(NSString *)event {
    BGMPlayerTrace(self.playbackTraceID, self.playbackTraceStartedAt, event);
}

- (void)observePlayer:(FSPlayer *)player {
    __weak typeof(self) weakSelf = self;
    __weak FSPlayer *weakPlayer = player;
    NSUInteger generation = self.playbackGeneration;
    NSString *traceID = self.playbackTraceID;
    NSTimeInterval traceStartedAt = self.playbackTraceStartedAt;
    NSArray<NSNotificationName> *diagnosticNames = @[
        FSPlayerOpenInputNotification, FSPlayerFindStreamInfoNotification, FSPlayerComponentOpenNotification,
        FSPlayerVideoDecoderOpenNotification, FSPlayerIsPreparedToPlayNotification,
        FSPlayerFirstVideoFrameDecodedNotification, FSPlayerFirstAudioFrameDecodedNotification,
        FSPlayerFirstVideoFrameRenderedNotification, FSPlayerFirstAudioFrameRenderedNotification,
        FSPlayerLoadStateDidChangeNotification, FSPlayerPlaybackStateDidChangeNotification,
        FSPlayerDidFinishNotification, FSPlayerVideoDecoderFatalNotification
    ];
    for (NSNotificationName name in diagnosticNames) {
        // Observe inline to avoid attributing a main-queue wait to the engine.
        // Only immutable trace data is captured; no UIKit or player state is read.
        id token = [NSNotificationCenter.defaultCenter addObserverForName:name object:player queue:nil usingBlock:^(NSNotification *note) {
            BGMPlayerTrace(traceID, traceStartedAt, [NSString stringWithFormat:@"notification received %@", note.name]);
        }];
        [self.playerObservers addObject:token];
    }
    NSArray<NSNotificationName> *names = @[FSPlayerIsPreparedToPlayNotification, FSPlayerLoadStateDidChangeNotification,
        FSPlayerPlaybackStateDidChangeNotification, FSPlayerDidFinishNotification, FSPlayerVideoDecoderFatalNotification,
        FSPlayerFirstVideoFrameRenderedNotification, FSPlayerPictureInPictureStateDidChangeNotification];
    for (NSNotificationName name in names) {
        id token = [NSNotificationCenter.defaultCenter addObserverForName:name object:player queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            __strong typeof(weakSelf) self = weakSelf;
            FSPlayer *current = weakPlayer;
            if (!self || !current || self.player != current || self.playbackGeneration != generation) return;
            if ([note.name isEqualToString:FSPlayerFirstVideoFrameRenderedNotification]) {
                self.firstVideoFrameRendered = YES;
                [self sampleAmbientFrameForce:YES];
            }
            if ([note.name isEqualToString:FSPlayerPictureInPictureStateDidChangeNotification]) {
                [self pictureInPictureStateChanged:note];
                return;
            }
            if ([note.name isEqualToString:FSPlayerPlaybackStateDidChangeNotification] && current.isPictureInPictureActive
                && !self.audioInterrupted && !self.restoringAfterInterruption && self.playerVisible && !self.fullscreenCovered) {
                // The system PiP controls call FSPlayer directly, bypassing our play button.
                if (current.playbackSchedule == FSPlayerPlaybackSchedulePaused) self.wantsPlayback = NO;
                else if (current.playbackSchedule == FSPlayerPlaybackScheduleStarted) self.wantsPlayback = YES;
            }
            if ([note.name isEqualToString:FSPlayerPlaybackStateDidChangeNotification] && !self.audioInterrupted
                && current.playbackSchedule == FSPlayerPlaybackScheduleStarted) self.restoringAfterInterruption = NO;
            if ([note.name isEqualToString:FSPlayerIsPreparedToPlayNotification]) {
                [self logPlaybackEvent:@"prepared handler begin"];
                [self reconcilePlayback];
                [self logPlaybackEvent:@"prepared handler end"];
            }
            BOOL fatalDecoderError = [note.name isEqualToString:FSPlayerVideoDecoderFatalNotification];
            if ([note.name isEqualToString:FSPlayerDidFinishNotification] || fatalDecoderError) {
                self.wantsPlayback = NO;
                self.finished = YES;
                [self clearAmbientFrame];
                [self endTemporaryDoubleSpeed];
                [self cancelPlayerPanGesture];
                [current pause];
                [self.spinner stopAnimating];
                [self refreshControls];
                if (fatalDecoderError || [note.userInfo[FSPlayerDidFinishReasonUserInfoKey] integerValue] == FSFinishReasonPlaybackError) {
                    NSNumber *code = note.userInfo[@"code"];
                    NSString *errorCode = code ? code.stringValue : (fatalDecoderError ? @"DECODER_FATAL" : @"PLAYBACK_ERROR");
                    NSString *message = code ? [NSString stringWithFormat:@"视频播放失败（错误码 %@）", code] : @"视频播放失败，请重试";
                    [self reportFailure:message errorCode:errorCode player:current];
                }
                return;
            }
            [self refreshControls];
        }];
        [self.playerObservers addObject:token];
    }
    self.progressTimer = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
        __strong typeof(weakSelf) self = weakSelf;
        FSPlayer *current = weakPlayer;
        if (self && current && self.player == current && self.playbackGeneration == generation) [self refreshProgress];
    }];
    [NSRunLoop.mainRunLoop addTimer:self.progressTimer forMode:NSRunLoopCommonModes];
}

- (void)reportFailure:(NSString *)message errorCode:(NSString *)errorCode player:(FSPlayer *)player {
    NSUInteger generation = self.playbackGeneration;
    __weak typeof(self) weakSelf = self;
    __weak FSPlayer *weakPlayer = player;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && weakPlayer && self.player == weakPlayer && self.playbackGeneration == generation && self.failureHandler) self.failureHandler(message, errorCode);
    });
}

- (void)reconcilePlayback {
    FSPlayer *player = self.player;
    if (self.appActive) [self recoverDecoderIfNeeded];
    BOOL presentationAllowsPlayback = self.appActive || player.isPictureInPictureActive || self.pictureInPictureStartPending;
    BOOL allowed = self.wantsPlayback && self.playerVisible && presentationAllowsPlayback && !self.audioInterrupted && !self.fullscreenCovered;
    [self logPlaybackEvent:[NSString stringWithFormat:
        @"reconcilePlayback begin allowed=%d wants=%d visible=%d active=%d interrupted=%d covered=%d",
        allowed, self.wantsPlayback, self.playerVisible, self.appActive, self.audioInterrupted, self.fullscreenCovered]];
    player.shouldAutoplay = NO;
    if (allowed && player.isPreparedToPlay) {
        [self applyPlaybackRate];
        FSPlayerPlaybackSchedule schedule = player.playbackSchedule;
        // FSPlayer reports isPlaying=YES for Prepared even with autoplay disabled.
        // Prepared still needs an explicit play command; paused playback needs one to resume.
        BOOL needsStart = self.restoringAfterInterruption || schedule == FSPlayerPlaybackSchedulePrepared || !player.isPlaying;
        [self logPlaybackEvent:[NSString stringWithFormat:@"playback start decision schedule=%ld needsStart=%d",
            (long)schedule, needsStart]];
        if (needsStart) {
            NSError *error = nil;
            AVAudioSession *session = AVAudioSession.sharedInstance;
            [self logPlaybackEvent:@"setCategory(Playback) begin"];
            NSTimeInterval startedAt = BGMPlayerClock();
            BOOL configured = [session setCategory:AVAudioSessionCategoryPlayback error:&error];
            [self logPlaybackEvent:[NSString stringWithFormat:@"setCategory(Playback) end duration=%.3fms success=%d errorDomain=%@ errorCode=%ld",
                (BGMPlayerClock() - startedAt) * 1000, configured, error.domain ?: @"none", (long)error.code]];
            BOOL activated = NO;
            if (configured) {
                [self logPlaybackEvent:@"setActive(YES) begin"];
                startedAt = BGMPlayerClock();
                activated = [session setActive:YES error:&error];
                [self logPlaybackEvent:[NSString stringWithFormat:@"setActive(YES) end duration=%.3fms success=%d errorDomain=%@ errorCode=%ld",
                    (BGMPlayerClock() - startedAt) * 1000, activated, error.domain ?: @"none", (long)error.code]];
            } else {
                [self logPlaybackEvent:@"setActive(YES) skipped because setCategory failed"];
            }
            if (!activated) {
                self.wantsPlayback = NO;
                NSString *errorCode = error ? [NSString stringWithFormat:@"%ld", (long)error.code] : @"AUDIO_SESSION";
                [self reportFailure:@"无法启用音频播放，请重试" errorCode:errorCode player:player];
            } else {
                self.audioSessionActive = YES;
                [self logPlaybackEvent:@"play begin"];
                startedAt = BGMPlayerClock();
                [player play];
                [self logPlaybackEvent:[NSString stringWithFormat:@"play returned duration=%.3fms (not a first-frame signal)",
                    (BGMPlayerClock() - startedAt) * 1000]];
            }
        } else {
            [self logPlaybackEvent:@"play skipped because playback has already started"];
        }
    } else {
        [self logPlaybackEvent:@"pause branch (playback disallowed or not prepared)"];
        [self endTemporaryDoubleSpeed];
        [player pause];
        if (self.appInBackground && !player.isPictureInPictureActive) self.needsDecoderRecovery = YES;
    }
    [self refreshControls];
    [self logPlaybackEvent:@"reconcilePlayback end"];
}

- (void)refreshControls {
    [self updatePictureInPicturePreparation];
    BOOL hasPlayer = self.player != nil;
    self.playButton.enabled = hasPlayer;
    self.speedButton.enabled = hasPlayer;
    BOOL requested = hasPlayer && self.wantsPlayback && !self.finished;
    [self.playButton setImage:[UIImage systemImageNamed:requested ? @"pause.fill" : @"play.fill"] forState:UIControlStateNormal];
    self.playButton.accessibilityLabel = requested ? @"暂停" : (self.finished ? @"重新播放" : @"播放");
    BOOL loading = requested && self.playerVisible && self.appActive && !self.audioInterrupted && !self.fullscreenCovered
        && (!self.player.isPreparedToPlay || (self.player.loadState & FSPlayerLoadStateStalled) != 0);
    if (loading && self.statusOverlay.hidden) [self.spinner startAnimating]; else [self.spinner stopAnimating];
    if (!requested || !self.player.isPlaying || UIAccessibilityIsVoiceOverRunning()) [self showControls];
    else [self scheduleControlsHide];
    [self refreshProgress];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if ((gestureRecognizer == self.speedLongPress || gestureRecognizer == self.playerPan || gestureRecognizer == self.seekDoubleTap)
        && !self.titleBar.hidden && [touch.view isDescendantOfView:self.titleBar]) return NO;
    return ![touch.view isDescendantOfView:self.controlBar] && ![touch.view isDescendantOfView:self.statusOverlay]
        && ![touch.view isDescendantOfView:self.backButton];
}

- (void)hideControls {
    [self.controlsTimer invalidate];
    self.controlsTimer = nil;
    self.titleBar.hidden = YES;
    self.controlBar.hidden = YES;
}

- (void)toggleControls {
    if (self.temporaryDoubleSpeed) return;
    if (self.controlBar.hidden || !self.player.isPlaying || UIAccessibilityIsVoiceOverRunning()) {
        [self showControls];
    } else {
        [self hideControls];
    }
}

- (void)showControls {
    BOOL hidden = !self.statusOverlay.hidden || self.temporaryDoubleSpeed;
    self.titleBar.hidden = hidden || ![self isLandscapeLayout];
    self.controlBar.hidden = hidden;
    [self.controlsTimer invalidate];
    self.controlsTimer = nil;
    [self scheduleControlsHide];
}

- (void)scheduleControlsHide {
    if (self.controlsTimer || self.controlBar.hidden || !self.player.isPlaying || !self.wantsPlayback || self.seeking
        || self.temporaryDoubleSpeed || self.speedMenuVisible || UIAccessibilityIsVoiceOverRunning()) return;
    __weak typeof(self) weakSelf = self;
    __weak FSPlayer *weakPlayer = self.player;
    NSUInteger generation = self.playbackGeneration;
    self.controlsTimer = [NSTimer timerWithTimeInterval:4 repeats:NO block:^(NSTimer *timer) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.player != weakPlayer || self.playbackGeneration != generation) return;
        self.controlsTimer = nil;
        if (!self.player.isPlaying || !self.wantsPlayback || self.seeking || self.temporaryDoubleSpeed
            || self.speedMenuVisible || UIAccessibilityIsVoiceOverRunning()) return;
        self.titleBar.hidden = YES;
        self.controlBar.hidden = YES;
    }];
    [NSRunLoop.mainRunLoop addTimer:self.controlsTimer forMode:NSRunLoopCommonModes];
}

- (void)voiceOverChanged:(NSNotification *)notification { [self showControls]; }

- (BOOL)canSampleAmbientFrame {
    return self.ambientSamplingEnabled
        && self.ambientFrameHandler != nil
        && self.player != nil
        && self.firstVideoFrameRendered
        && self.playerVisible
        && self.appActive
        && !self.fullscreenController
        && !self.fullscreenTransition
        && !self.fullscreenCovered
        && !self.finished
        && !self.player.isPictureInPictureActive;
}

- (void)sampleAmbientFrameForce:(BOOL)force {
    if (![self canSampleAmbientFrame]) return;
    if (!force && !self.player.isPlaying) return;
    NSTimeInterval now = BGMPlayerClock();
    if (!force && (now - self.lastAmbientSampleAt) < 0.22) return;
    id<FSVideoRenderingProtocol> renderer = (id<FSVideoRenderingProtocol>)self.player.view;
    if (![renderer respondsToSelector:@selector(snapshot)]) return;
    UIImage *frame = [renderer snapshot];
    if (!frame || !frame.CGImage) return;
    self.lastAmbientSampleAt = now;
    self.ambientActive = YES;
    self.ambientFrameHandler(frame);
}

- (void)clearAmbientFrame {
    self.lastAmbientSampleAt = 0;
    if (self.ambientActive) {
        self.ambientActive = NO;
        if (self.ambientFrameHandler) self.ambientFrameHandler(nil);
    }
}

- (void)refreshProgress {
    NSTimeInterval duration = self.player.duration;
    NSTimeInterval current = self.player.currentPlaybackTime;
    BOOL seekable = self.player.isPreparedToPlay && isfinite(duration) && duration > 0;
    self.seekSlider.enabled = seekable;
    if (!self.seeking) {
        self.seekSlider.value = seekable && isfinite(current) ? (float)MAX(0, MIN(1, current / duration)) : 0;
        self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@", BGMTimeString(current), seekable ? BGMTimeString(duration) : @"--:--"];
        self.seekSlider.accessibilityValue = self.timeLabel.text;
    }
    [self sampleAmbientFrameForce:NO];
}

- (void)togglePlayback {
    if (!self.player) return;
    if (self.finished) {
        self.finished = NO;
        self.player.currentPlaybackTime = 0;
    }
    self.wantsPlayback = !self.wantsPlayback;
    if (!self.wantsPlayback) self.restoringAfterInterruption = NO;
    [self reconcilePlayback];
}
- (void)beginSeeking { [self hideGestureFeedback]; self.seeking = YES; [self showControls]; }
- (void)previewSeek {
    if (self.seekSlider.isScrubbing) self.seeking = YES;
    NSTimeInterval target = self.seekSlider.value * self.player.duration;
    self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@", BGMTimeString(target), BGMTimeString(self.player.duration)];
    self.seekSlider.accessibilityValue = self.timeLabel.text;
    // VoiceOver changes the value without a touch-down/up sequence.
    if (!self.seekSlider.isScrubbing) [self commitSeek];
}
- (void)commitSeek {
    [self seekToTime:self.seekSlider.value * self.player.duration];
    self.seeking = NO;
    [self scheduleControlsHide];
    [self refreshProgress];
}
- (void)cancelSeek { self.seeking = NO; [self refreshProgress]; }
- (void)pause { self.wantsPlayback = NO; self.restoringAfterInterruption = NO; [self reconcilePlayback]; }

- (void)clearPlayer {
    [self logPlaybackEvent:@"clearPlayer begin"];
    [self clearAmbientFrame];
    [self endTemporaryDoubleSpeed];
    [self cancelPlayerPanGesture];
    self.playbackGeneration += 1;
    [self.controlsTimer invalidate];
    self.controlsTimer = nil;
    [self.progressTimer invalidate];
    self.progressTimer = nil;
    for (id token in self.playerObservers) [NSNotificationCenter.defaultCenter removeObserver:token];
    [self.playerObservers removeAllObjects];
    FSPlayer *old = self.player;
    self.player = nil;
    self.pictureInPictureStartPending = NO;
    self.pictureInPicturePrepared = NO;
    self.firstVideoFrameRendered = NO;
    self.needsDecoderRecovery = NO;
    self.restoringAfterInterruption = NO;
    old.pictureInPictureRestoreUIHandler = nil;
    [old destroyPictureInPictureController];
    [old.view removeFromSuperview];
    [old pause];
    [self logPlaybackEvent:@"shutdown begin"];
    NSTimeInterval startedAt = BGMPlayerClock();
    [old shutdown];
    [self logPlaybackEvent:[NSString stringWithFormat:@"shutdown returned duration=%.3fms",
        (BGMPlayerClock() - startedAt) * 1000]];
    if (self.audioSessionActive) {
        [self logPlaybackEvent:@"setActive(NO) begin"];
        NSError *error = nil;
        startedAt = BGMPlayerClock();
        BOOL deactivated = [AVAudioSession.sharedInstance setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&error];
        [self logPlaybackEvent:[NSString stringWithFormat:@"setActive(NO) end duration=%.3fms success=%d errorDomain=%@ errorCode=%ld",
            (BGMPlayerClock() - startedAt) * 1000, deactivated, error.domain ?: @"none", (long)error.code]];
        self.audioSessionActive = NO;
    }
    self.seeking = NO;
    [self.spinner stopAnimating];
    [self logPlaybackEvent:@"clearPlayer end"];
    self.playbackTraceID = nil;
    self.playbackTraceStartedAt = 0;
}

- (void)stop {
    self.wantsPlayback = NO;
    [self clearPlayer];
    self.finished = NO;
    [self setPlayerFullScreen:NO animated:NO];
    [self refreshControls];
}

- (void)setPlayerVisible:(BOOL)visible {
    // Presenting our own fullscreen controller hides the source page, not the player.
    if (!visible && self.fullscreenController) return;
    _playerVisible = visible;
    [self reconcilePlayback];
}

- (void)applicationInactive:(NSNotification *)notification {
    BOOL enteringBackground = [notification.name isEqualToString:UIApplicationDidEnterBackgroundNotification];
    if (enteringBackground) self.appInBackground = YES;
    if (self.appActive) {
        [self updatePictureInPicturePreparation];
        // AVKit starts the prepared inline controller when the app actually
        // backgrounds. Do not explicitly open PiP for Control Center or alerts.
        self.pictureInPictureStartPending = self.pictureInPicturePrepared && [self canPreparePictureInPicture];
        if (self.pictureInPictureStartPending) [self schedulePictureInPictureStartTimeout];
    }
    self.appActive = NO;
    [self endTemporaryDoubleSpeed];
    [self cancelPlayerPanGesture];
    [self reconcilePlayback];
}
- (void)applicationActive:(NSNotification *)notification {
    self.appActive = YES;
    self.appInBackground = NO;
    self.pictureInPictureStartPending = NO;
    [self.player stopPictureInPicture];
    [self reconcilePlayback];
}

- (BOOL)canPreparePictureInPicture {
    return self.player.isPreparedToPlay && self.firstVideoFrameRendered && self.wantsPlayback && !self.finished
        && self.playerVisible && !self.fullscreenCovered && !self.audioInterrupted;
}

- (void)updatePictureInPicturePreparation {
    FSPlayer *player = self.player;
    if (!player) return;
    if (![self canPreparePictureInPicture]) {
        self.pictureInPictureStartPending = NO;
        // Keep an active PiP window when its system pause button is used.
        if (!player.isPictureInPictureActive || !self.playerVisible || self.fullscreenCovered || self.finished) {
            [player destroyPictureInPictureController];
            self.pictureInPicturePrepared = NO;
        }
        return;
    }
    if (!self.appActive || self.pictureInPicturePrepared) return;
    __weak typeof(self) weakSelf = self;
    __weak FSPlayer *weakPlayer = player;
    NSUInteger generation = self.playbackGeneration;
    player.pictureInPictureRestoreUIHandler = ^(void (^completion)(BOOL)) {
        __strong typeof(weakSelf) self = weakSelf;
        // The playback page and its optional fullscreen presentation stay mounted.
        completion(self && weakPlayer && self.player == weakPlayer && self.playbackGeneration == generation
            && self.playerVisible && !self.fullscreenCovered && self.window != nil);
    };
    self.pictureInPicturePrepared = [player preparePictureInPictureController];
}

- (void)schedulePictureInPictureStartTimeout {
    __weak typeof(self) weakSelf = self;
    __weak FSPlayer *weakPlayer = self.player;
    NSUInteger generation = self.playbackGeneration;
    NSUInteger attempt = ++self.pictureInPictureStartAttempt;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !weakPlayer || self.player != weakPlayer || self.playbackGeneration != generation
            || self.pictureInPictureStartAttempt != attempt
            || !self.pictureInPictureStartPending || weakPlayer.isPictureInPictureActive) return;
        // The automatic transition is asynchronous. Suspend if AVKit never starts it.
        self.pictureInPictureStartPending = NO;
        [weakPlayer stopPictureInPicture];
        [self logPlaybackEvent:@"picture in picture start timed out"];
        [self reconcilePlayback];
    });
}

- (void)pictureInPictureStateChanged:(NSNotification *)notification {
    self.pictureInPictureStartPending = NO;
    NSError *error = notification.userInfo[FSPlayerPictureInPictureErrorUserInfoKey];
    [self logPlaybackEvent:[NSString stringWithFormat:@"picture in picture active=%d error=%@",
        self.player.isPictureInPictureActive, error ?: @"none"]];
    // A failed/closed PiP pauses in background; returning to foreground keeps the
    // user's play intent. This notification must never become a fatal stream error.
    [self reconcilePlayback];
}

- (void)refreshVideoRenderer {
    id<FSVideoRenderingProtocol> renderer = (id<FSVideoRenderingProtocol>)self.player.view;
    if ([renderer respondsToSelector:@selector(setNeedsRefreshCurrentPic)]) [renderer setNeedsRefreshCurrentPic];
}

- (void)recoverDecoderIfNeeded {
    FSPlayer *player = self.player;
    if (!self.needsDecoderRecovery || !player.isPreparedToPlay || self.finished) return;
    self.needsDecoderRecovery = NO;
    // VideoToolbox sessions can be reclaimed even when the video was already paused.
    // Reopen only the video component through the public API; FSPlayer seeks back
    // to its cached position and retains pause state (including one-frame refresh).
    if ([player.monitor.vdecoder hasPrefix:@"avcodec-hw "]) {
        BOOL recovered = [player switchVideoDecoder:YES];
        [self logPlaybackEvent:[NSString stringWithFormat:@"foreground video decoder recovery accepted=%d", recovered]];
        if (!recovered) {
            self.wantsPlayback = NO;
            [self reportFailure:@"无法恢复视频解码，请重试" errorCode:@"DECODER_RECOVERY" player:player];
        }
    }
    [self refreshVideoRenderer];
}

- (void)audioInterruption:(NSNotification *)notification {
    FSPlayer *player = self.player;
    NSUInteger generation = self.playbackGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !player || self.player != player || self.playbackGeneration != generation) return;
        BOOL began = [notification.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan;
        self.audioInterrupted = began;
        if (!began && ([notification.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue] & AVAudioSessionInterruptionOptionShouldResume) == 0) self.wantsPlayback = NO;
        // The engine pause notification can arrive after interruption end. Ignore
        // that stale pause as a PiP user action until the requested resume starts.
        self.restoringAfterInterruption = self.wantsPlayback;
        [self reconcilePlayback];
    });
}
- (void)audioRouteChanged:(NSNotification *)notification {
    if ([notification.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue] != AVAudioSessionRouteChangeReasonOldDeviceUnavailable) return;
    FSPlayer *player = self.player;
    NSUInteger generation = self.playbackGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && player && self.player == player && self.playbackGeneration == generation) [self pause];
    });
}

- (void)toggleFullscreen { [self setPlayerFullScreen:self.fullscreenController == nil animated:YES]; }
- (void)exitFullscreen { [self setPlayerFullScreen:NO animated:YES]; }

- (UIViewController *)owningViewController {
    UIResponder *responder = self.nextResponder;
    while (responder && ![responder isKindOfClass:UIViewController.class]) responder = responder.nextResponder;
    return (UIViewController *)responder;
}

- (void)setPlayerFullScreen:(BOOL)fullScreen animated:(BOOL)animated {
    [self endTemporaryDoubleSpeed];
    [self cancelPlayerPanGesture];
    if (self.fullscreenTransition) {
        if (!fullScreen) self.pendingFullscreenExit = YES;
        return;
    }
    if (!fullScreen) {
        BGMSourceFullscreenController *controller = self.fullscreenController;
        if (!controller) return;
        self.fullscreenTransition = YES;
        __weak typeof(self) weakSelf = self;
        [controller dismissViewControllerAnimated:animated completion:^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self restoreInlineHost];
            if (UIInterfaceOrientationIsLandscape(self.window.windowScene.interfaceOrientation)) {
                [UIViewController attemptRotationToDeviceOrientation];
            }
            [self updateOrientationLayout];
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf updateOrientationLayout];
                [weakSelf sampleAmbientFrameForce:YES];
            });
        }];
        return;
    }
    if (self.fullscreenController || !self.window || !self.superview) return;
    UIViewController *presenter = [self owningViewController];
    if (!presenter || presenter.presentedViewController || presenter.isBeingDismissed) return;
    self.inlineSuperview = self.superview;
    self.inlineIndex = [self.superview.subviews indexOfObjectIdenticalTo:self];
    self.inlineFrame = self.frame;
    self.inlineTranslatesMask = self.translatesAutoresizingMaskIntoConstraints;
    NSMutableArray<NSLayoutConstraint *> *constraints = [NSMutableArray array];
    for (UIView *ancestor = self.superview; ancestor; ancestor = ancestor.superview) {
        for (NSLayoutConstraint *constraint in ancestor.constraints) {
            if (constraint.firstItem == self || constraint.secondItem == self) [constraints addObject:constraint];
        }
    }
    self.inlineConstraints = constraints;
    [NSLayoutConstraint deactivateConstraints:constraints];
    self.fullscreenTransition = YES;
    self.pendingFullscreenExit = NO;
    BGMSourceFullscreenController *controller = [[BGMSourceFullscreenController alloc] init];
    controller.host = self;
    controller.modalPresentationStyle = UIModalPresentationFullScreen;
    controller.transitioningDelegate = controller;
    controller.modalPresentationCapturesStatusBarAppearance = YES;
    self.fullscreenController = controller;
    [self updateControlsForFullscreen:YES];
    [controller.view addSubview:self];
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.fullscreenConstraints = @[
        [self.leadingAnchor constraintEqualToAnchor:controller.view.leadingAnchor],
        [self.trailingAnchor constraintEqualToAnchor:controller.view.trailingAnchor],
        [self.topAnchor constraintEqualToAnchor:controller.view.topAnchor],
        [self.bottomAnchor constraintEqualToAnchor:controller.view.bottomAnchor]
    ];
    [NSLayoutConstraint activateConstraints:self.fullscreenConstraints];
    [self.fullscreenButton setImage:[UIImage systemImageNamed:@"arrow.down.right.and.arrow.up.left"] forState:UIControlStateNormal];
    self.fullscreenButton.accessibilityLabel = @"退出全屏";
    __weak typeof(self) weakSelf = self;
    [presenter presentViewController:controller animated:animated completion:^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self.fullscreenController != controller) return;
        self.fullscreenTransition = NO;
        if (self.pendingFullscreenExit) {
            self.pendingFullscreenExit = NO;
            [self setPlayerFullScreen:NO animated:NO];
            return;
        }
        [self showControls];
        UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, self.fullscreenButton);
    }];
}

- (void)fullscreenVisibilityChanged:(BOOL)visible {
    self.fullscreenCovered = !visible;
    [self reconcilePlayback];
}

- (void)restoreInlineHost {
    BGMSourceFullscreenController *controller = self.fullscreenController;
    if (!controller) return;
    UIView *parent = self.inlineSuperview;
    [NSLayoutConstraint deactivateConstraints:self.fullscreenConstraints];
    self.fullscreenConstraints = nil;
    [self removeFromSuperview];
    self.transform = CGAffineTransformIdentity;
    self.translatesAutoresizingMaskIntoConstraints = self.inlineTranslatesMask;
    self.frame = self.inlineFrame;
    controller.host = nil;
    self.fullscreenController = nil;
    if (parent) {
        [parent insertSubview:self atIndex:MIN(self.inlineIndex, parent.subviews.count)];
        [NSLayoutConstraint activateConstraints:self.inlineConstraints];
    }
    [self updateControlsForFullscreen:NO];
    if (parent) {
        [parent layoutIfNeeded];
    }
    self.inlineConstraints = nil;
    self.inlineSuperview = nil;
    self.fullscreenCovered = NO;
    self.fullscreenTransition = NO;
    self.pendingFullscreenExit = NO;
    [self.fullscreenButton setImage:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right"] forState:UIControlStateNormal];
    self.fullscreenButton.accessibilityLabel = @"全屏播放";
    if (!parent.window) self.playerVisible = NO;
    [self reconcilePlayback];
    [self showControls];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, self.fullscreenButton);
}

+ (BOOL)controllerContainsFullscreen:(UIViewController *)controller {
    if (!controller) return NO;
    if ([controller isKindOfClass:BGMSourceFullscreenController.class]) return !controller.isBeingDismissed;
    if ([self controllerContainsFullscreen:controller.presentedViewController]) return YES;
    for (UIViewController *child in controller.childViewControllers) if ([self controllerContainsFullscreen:child]) return YES;
    return NO;
}
+ (UIInterfaceOrientationMask)playerOrientationsForWindow:(UIWindow *)window {
    return [self controllerContainsFullscreen:window.rootViewController] ? UIInterfaceOrientationMaskLandscape : 0;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self.progressTimer invalidate];
    [self.controlsTimer invalidate];
    [self.gestureFeedbackTimer invalidate];
    [self.volumeViewHideTimer invalidate];
    for (id token in self.playerObservers) [NSNotificationCenter.defaultCenter removeObserver:token];
    for (id token in self.lifecycleObservers) [NSNotificationCenter.defaultCenter removeObserver:token];
    [_player shutdown];
}
@end
