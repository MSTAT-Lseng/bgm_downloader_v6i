#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Main-thread UIKit host for FSPlayer's FFmpeg playback engine.
/// Keeps upstream Objective-C APIs out of the feature's Swift implementation.
@interface BGMSourcePlayerHost : UIView

@property (nonatomic, copy, nullable) void (^failureHandler)(NSString *message, NSString * _Nullable errorCode);
@property (nonatomic, copy, nullable) void (^retryHandler)(void);
@property (nonatomic, copy, nullable) void (^openInBrowserHandler)(void);
@property (nonatomic) float longPressPlaybackRate;
@property (nonatomic) NSTimeInterval doubleTapSeekInterval;
@property (nonatomic) BOOL ambientSamplingEnabled;
@property (nonatomic, copy, nullable) void (^ambientFrameHandler)(UIImage * _Nullable frame);

- (void)playURL:(NSURL *)URL
        headers:(NSDictionary<NSString *, NSString *> *)headers
        cookies:(NSArray<NSHTTPCookie *> *)cookies
          title:(NSString *)title NS_SWIFT_NAME(play(url:headers:cookies:title:));
- (void)pause;
- (void)stop;
- (void)setStatus:(nullable NSString *)message
            image:(nullable UIImage *)image
          loading:(BOOL)loading
         canRetry:(BOOL)canRetry
 canOpenInBrowser:(BOOL)canOpenInBrowser
    NS_SWIFT_NAME(setStatus(_:image:loading:canRetry:canOpenInBrowser:));
- (void)setPlayerVisible:(BOOL)visible NS_SWIFT_NAME(setVisible(_:));
- (void)setPlayerFullScreen:(BOOL)fullScreen animated:(BOOL)animated NS_SWIFT_NAME(setFullScreen(_:animated:));

/// Landscape while this window presents the player's fullscreen controller; otherwise zero.
+ (UIInterfaceOrientationMask)playerOrientationsForWindow:(nullable UIWindow *)window
    NS_SWIFT_NAME(playerOrientations(for:));

@end

NS_ASSUME_NONNULL_END
