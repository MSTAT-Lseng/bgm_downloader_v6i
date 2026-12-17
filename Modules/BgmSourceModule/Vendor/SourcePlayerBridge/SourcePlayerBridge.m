#import "SourcePlayerBridge.h"
@import FSPlayer;
@import AVFAudio;
#import <math.h>

@class BGMSourceFullscreenController;

@interface BGMSourcePlayerHost () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) FSPlayer *player;
@property (nonatomic, strong) NSMutableArray<id> *playerObservers;
@property (nonatomic, strong) NSMutableArray<id> *lifecycleObservers;
@property (nonatomic, strong) NSTimer *progressTimer;
@property (nonatomic, strong) NSTimer *controlsTimer;
@property (nonatomic) NSUInteger playbackGeneration;
@property (nonatomic) BOOL wantsPlayback;
@property (nonatomic) BOOL playerVisible;
@property (nonatomic) BOOL appActive;
@property (nonatomic) BOOL audioInterrupted;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL seeking;
@property (nonatomic) BOOL fullscreenCovered;
@property (nonatomic) BOOL fullscreenTransition;
@property (nonatomic) BOOL pendingFullscreenExit;
@property (nonatomic) BOOL audioSessionActive;
@property (nonatomic, strong) UIView *renderContainer;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIButton *fullscreenButton;
@property (nonatomic, strong) UISlider *seekSlider;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIView *controlBar;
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
@end

@interface BGMSourceFullscreenController : UIViewController
@property (nonatomic, weak) BGMSourcePlayerHost *host;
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
        self.appActive = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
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
    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.textColor = UIColor.whiteColor;
    self.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.titleLabel.numberOfLines = 2;
    self.titleLabel.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.65];
    self.titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:self.titleLabel];
    self.playButton = [self controlWithSymbol:@"play.fill" label:@"播放" action:@selector(togglePlayback)];
    self.fullscreenButton = [self controlWithSymbol:@"arrow.up.left.and.arrow.down.right" label:@"全屏播放" action:@selector(toggleFullscreen)];
    self.seekSlider = [[UISlider alloc] init];
    self.seekSlider.tintColor = UIColor.systemBlueColor;
    self.seekSlider.accessibilityLabel = @"播放进度";
    [self.seekSlider.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [self.seekSlider addTarget:self action:@selector(beginSeeking) forControlEvents:UIControlEventTouchDown];
    [self.seekSlider addTarget:self action:@selector(previewSeek) forControlEvents:UIControlEventValueChanged];
    [self.seekSlider addTarget:self action:@selector(commitSeek) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [self.seekSlider addTarget:self action:@selector(cancelSeek) forControlEvents:UIControlEventTouchCancel];
    self.timeLabel = [[UILabel alloc] init];
    self.timeLabel.textColor = UIColor.whiteColor;
    self.timeLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightRegular];
    [self.timeLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    self.timeLabel.isAccessibilityElement = NO;
    UIStackView *bar = [[UIStackView alloc] initWithArrangedSubviews:@[self.playButton, self.seekSlider, self.timeLabel, self.fullscreenButton]];
    bar.axis = UILayoutConstraintAxisHorizontal;
    bar.alignment = UIStackViewAlignmentCenter;
    bar.spacing = 6;
    bar.layoutMargins = UIEdgeInsetsMake(0, 4, 0, 4);
    bar.layoutMarginsRelativeArrangement = YES;
    bar.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.7];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    self.controlBar = bar;
    [self addSubview:bar];
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    self.spinner.color = UIColor.whiteColor;
    self.spinner.accessibilityLabel = @"正在缓冲";
    self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:self.spinner];
    UILayoutGuide *safe = self.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.titleLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [self.titleLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [self.titleLabel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:4],
        [self.titleLabel.heightAnchor constraintGreaterThanOrEqualToConstant:44],
        [bar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [bar.heightAnchor constraintGreaterThanOrEqualToConstant:52],
        [self.spinner.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [self.spinner.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
    ]];
    [self refreshControls];
}

- (FSOptions *)optionsForURL:(NSURL *)URL headers:(NSDictionary<NSString *, NSString *> *)headers cookies:(NSArray<NSHTTPCookie *> *)cookies {
    FSOptions *options = [FSOptions optionsByDefault];
    // The host owns audio/lifecycle policy so invisible or manually paused media never resumes itself.
    options.automaticallySetupAudioSession = NO;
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
    [self clearPlayer];
    self.titleLabel.text = title;
    self.finished = NO;
    self.seeking = NO;
    self.audioInterrupted = NO;
    self.wantsPlayback = YES;
    FSOptions *options = [self optionsForURL:URL headers:headers cookies:cookies];
    if (!options) {
        self.wantsPlayback = NO;
        NSUInteger generation = self.playbackGeneration;
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self && self.playbackGeneration == generation && self.failureHandler) self.failureHandler(@"视频请求头格式无效");
        });
        [self refreshControls];
        return;
    }
    self.player = [[FSPlayer alloc] initWithContent:URL.isFileURL ? URL.path : URL.absoluteString options:options];
    if (!self.player) {
        self.wantsPlayback = NO;
        NSUInteger generation = self.playbackGeneration;
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self && self.playbackGeneration == generation && self.failureHandler) self.failureHandler(@"无法创建视频播放器，请重试");
        });
        [self refreshControls];
        return;
    }
    self.player.scalingMode = FSScalingModeAspectFit;
    self.player.shouldAutoplay = NO;
    UIView *surface = self.player.view;
    surface.frame = self.renderContainer.bounds;
    surface.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.renderContainer addSubview:surface];
    [self observePlayer:self.player];
    [self.spinner startAnimating];
    [self.player prepareToPlay];
    [self showControls];
    [self refreshControls];
}

- (void)observePlayer:(FSPlayer *)player {
    __weak typeof(self) weakSelf = self;
    __weak FSPlayer *weakPlayer = player;
    NSUInteger generation = self.playbackGeneration;
    NSArray<NSNotificationName> *names = @[FSPlayerIsPreparedToPlayNotification, FSPlayerLoadStateDidChangeNotification,
        FSPlayerPlaybackStateDidChangeNotification, FSPlayerDidFinishNotification, FSPlayerVideoDecoderFatalNotification];
    for (NSNotificationName name in names) {
        id token = [NSNotificationCenter.defaultCenter addObserverForName:name object:player queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            __strong typeof(weakSelf) self = weakSelf;
            FSPlayer *current = weakPlayer;
            if (!self || !current || self.player != current || self.playbackGeneration != generation) return;
            if ([note.name isEqualToString:FSPlayerIsPreparedToPlayNotification]) [self reconcilePlayback];
            BOOL fatalDecoderError = [note.name isEqualToString:FSPlayerVideoDecoderFatalNotification];
            if ([note.name isEqualToString:FSPlayerDidFinishNotification] || fatalDecoderError) {
                self.wantsPlayback = NO;
                self.finished = YES;
                [current pause];
                [self.spinner stopAnimating];
                [self refreshControls];
                if (fatalDecoderError || [note.userInfo[FSPlayerDidFinishReasonUserInfoKey] integerValue] == FSFinishReasonPlaybackError) {
                    NSNumber *code = note.userInfo[@"code"];
                    NSString *message = code ? [NSString stringWithFormat:@"视频播放失败（错误码 %@）", code] : @"视频播放失败，请重试";
                    [self reportFailure:message player:current];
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

- (void)reportFailure:(NSString *)message player:(FSPlayer *)player {
    NSUInteger generation = self.playbackGeneration;
    __weak typeof(self) weakSelf = self;
    __weak FSPlayer *weakPlayer = player;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self && weakPlayer && self.player == weakPlayer && self.playbackGeneration == generation && self.failureHandler) self.failureHandler(message);
    });
}

- (void)reconcilePlayback {
    FSPlayer *player = self.player;
    BOOL allowed = self.wantsPlayback && self.playerVisible && self.appActive && !self.audioInterrupted && !self.fullscreenCovered;
    player.shouldAutoplay = NO;
    if (allowed && player.isPreparedToPlay) {
        if (!player.isPlaying) {
            NSError *error = nil;
            AVAudioSession *session = AVAudioSession.sharedInstance;
            BOOL configured = [session setCategory:AVAudioSessionCategoryPlayback error:&error];
            BOOL activated = configured && [session setActive:YES error:&error];
            if (!activated) {
                self.wantsPlayback = NO;
                [self reportFailure:@"无法启用音频播放，请重试" player:player];
            } else {
                self.audioSessionActive = YES;
                [player play];
            }
        }
    } else {
        [player pause];
    }
    [self refreshControls];
}

- (void)refreshControls {
    BOOL hasPlayer = self.player != nil;
    self.playButton.enabled = hasPlayer;
    BOOL requested = hasPlayer && self.wantsPlayback && !self.finished;
    [self.playButton setImage:[UIImage systemImageNamed:requested ? @"pause.fill" : @"play.fill"] forState:UIControlStateNormal];
    self.playButton.accessibilityLabel = requested ? @"暂停" : (self.finished ? @"重新播放" : @"播放");
    BOOL loading = requested && self.playerVisible && self.appActive && !self.audioInterrupted && !self.fullscreenCovered
        && (!self.player.isPreparedToPlay || (self.player.loadState & FSPlayerLoadStateStalled) != 0);
    if (loading) [self.spinner startAnimating]; else [self.spinner stopAnimating];
    if (!requested || !self.player.isPlaying || UIAccessibilityIsVoiceOverRunning()) [self showControls];
    else [self scheduleControlsHide];
    [self refreshProgress];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    return ![touch.view isDescendantOfView:self.controlBar];
}

- (void)toggleControls {
    if (self.controlBar.hidden || !self.player.isPlaying || UIAccessibilityIsVoiceOverRunning()) {
        [self showControls];
    } else {
        [self.controlsTimer invalidate];
        self.controlsTimer = nil;
        self.titleLabel.hidden = YES;
        self.controlBar.hidden = YES;
    }
}

- (void)showControls {
    self.titleLabel.hidden = NO;
    self.controlBar.hidden = NO;
    [self.controlsTimer invalidate];
    self.controlsTimer = nil;
    [self scheduleControlsHide];
}

- (void)scheduleControlsHide {
    if (self.controlsTimer || self.controlBar.hidden || !self.player.isPlaying || !self.wantsPlayback || self.seeking || UIAccessibilityIsVoiceOverRunning()) return;
    __weak typeof(self) weakSelf = self;
    __weak FSPlayer *weakPlayer = self.player;
    NSUInteger generation = self.playbackGeneration;
    self.controlsTimer = [NSTimer timerWithTimeInterval:4 repeats:NO block:^(NSTimer *timer) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.player != weakPlayer || self.playbackGeneration != generation) return;
        self.controlsTimer = nil;
        if (!self.player.isPlaying || !self.wantsPlayback || self.seeking || UIAccessibilityIsVoiceOverRunning()) return;
        self.titleLabel.hidden = YES;
        self.controlBar.hidden = YES;
    }];
    [NSRunLoop.mainRunLoop addTimer:self.controlsTimer forMode:NSRunLoopCommonModes];
}

- (void)voiceOverChanged:(NSNotification *)notification { [self showControls]; }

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
}

- (void)togglePlayback {
    if (!self.player) return;
    if (self.finished) {
        self.finished = NO;
        self.player.currentPlaybackTime = 0;
    }
    self.wantsPlayback = !self.wantsPlayback;
    [self reconcilePlayback];
}
- (void)beginSeeking { self.seeking = YES; [self showControls]; }
- (void)previewSeek {
    if (self.seekSlider.isTracking) self.seeking = YES;
    NSTimeInterval target = self.seekSlider.value * self.player.duration;
    self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@", BGMTimeString(target), BGMTimeString(self.player.duration)];
    self.seekSlider.accessibilityValue = self.timeLabel.text;
    // VoiceOver changes the value without a touch-down/up sequence.
    if (!self.seekSlider.isTracking) [self commitSeek];
}
- (void)commitSeek {
    NSTimeInterval duration = self.player.duration;
    if (self.player.isPreparedToPlay && isfinite(duration) && duration > 0) {
        self.player.currentPlaybackTime = MIN(self.seekSlider.value * duration, MAX(0, duration - 0.1));
        self.finished = NO;
    }
    self.seeking = NO;
    [self scheduleControlsHide];
    [self refreshProgress];
}
- (void)cancelSeek { self.seeking = NO; [self refreshProgress]; }
- (void)pause { self.wantsPlayback = NO; [self reconcilePlayback]; }

- (void)clearPlayer {
    self.playbackGeneration += 1;
    [self.controlsTimer invalidate];
    self.controlsTimer = nil;
    [self.progressTimer invalidate];
    self.progressTimer = nil;
    for (id token in self.playerObservers) [NSNotificationCenter.defaultCenter removeObserver:token];
    [self.playerObservers removeAllObjects];
    FSPlayer *old = self.player;
    self.player = nil;
    [old.view removeFromSuperview];
    [old pause];
    [old shutdown];
    if (self.audioSessionActive) {
        [AVAudioSession.sharedInstance setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
        self.audioSessionActive = NO;
    }
    self.seeking = NO;
    [self.spinner stopAnimating];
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
    self.appActive = NO;
    [self reconcilePlayback];
}
- (void)applicationActive:(NSNotification *)notification {
    self.appActive = YES;
    [self reconcilePlayback];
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

- (UIViewController *)owningViewController {
    UIResponder *responder = self.nextResponder;
    while (responder && ![responder isKindOfClass:UIViewController.class]) responder = responder.nextResponder;
    return (UIViewController *)responder;
}

- (void)setPlayerFullScreen:(BOOL)fullScreen animated:(BOOL)animated {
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
            [weakSelf restoreInlineHost];
            [UIViewController attemptRotationToDeviceOrientation];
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
    self.fullscreenController = controller;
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
    self.translatesAutoresizingMaskIntoConstraints = self.inlineTranslatesMask;
    self.frame = self.inlineFrame;
    if (parent) {
        [parent insertSubview:self atIndex:MIN(self.inlineIndex, parent.subviews.count)];
        [NSLayoutConstraint activateConstraints:self.inlineConstraints];
    }
    controller.host = nil;
    self.fullscreenController = nil;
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
    if ([controller isKindOfClass:BGMSourceFullscreenController.class]) return YES;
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
    for (id token in self.playerObservers) [NSNotificationCenter.defaultCenter removeObserver:token];
    for (id token in self.lifecycleObservers) [NSNotificationCenter.defaultCenter removeObserver:token];
    [_player shutdown];
}
@end
