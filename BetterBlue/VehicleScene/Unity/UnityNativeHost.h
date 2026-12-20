#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Optional UaaL loader. Keeping the dependency dynamic also supports builds without Unity.
NS_SWIFT_UI_ACTOR
@interface UnityNativeHost : NSObject
@property(nonatomic, readonly, getter=isAvailable) BOOL available;
- (BOOL)startWithWindow:(UIWindow *)window NS_SWIFT_NAME(start(window:));
- (BOOL)setPresenting:(BOOL)presenting NS_SWIFT_NAME(present(_:));
- (void)setPaused:(BOOL)paused;
- (void)send:(NSString *)json;
- (void)unload;
@end

NS_ASSUME_NONNULL_END
