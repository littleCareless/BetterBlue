#import "UnityNativeHost.h"
#import <mach-o/dyld.h>
#import <crt_externs.h>

// Only the Objective-C UaaL methods from the public UnityFramework API.
// Using a protocol here avoids linking Unity into Filament-only builds.
@protocol UnityFrameworkListener <NSObject>
- (void)unityDidUnload:(NSNotification *)notification;
- (void)unityDidQuit:(NSNotification *)notification;
@end

@protocol UnityFrameworkAPI <NSObject>
+ (id<UnityFrameworkAPI>)getInstance;
- (id<UIApplicationDelegate>)appController;
- (void)setExecuteHeader:(const struct mach_header_64 *)header;
- (void)setDataBundleId:(const char *)bundleID;
- (void)runEmbeddedWithArgc:(int)argc argv:(char **)argv appLaunchOpts:(NSDictionary *)options;
- (void)pause:(bool)paused;
- (void)unloadApplication;
- (void)registerFrameworkListener:(id<UnityFrameworkListener>)listener;
- (void)unregisterFrameworkListener:(id<UnityFrameworkListener>)listener;
- (void)sendMessageToGOWithName:(const char *)object functionName:(const char *)method message:(const char *)message;
@end

@interface UnityNativeHost () <UnityFrameworkListener>
@end

@implementation UnityNativeHost {
    id<UnityFrameworkAPI> _framework;
    __weak UIWindow *_nativeWindow;
    __weak UIWindow *_unityWindow;
    UIColor *_nativeWindowColor;
    UIColor *_nativeViewColor;
    BOOL _nativeWindowWasOpaque;
    BOOL _nativeViewWasOpaque;
    BOOL _hasStarted;
    BOOL _presenting;
    BOOL _paused;
}

- (NSURL *)frameworkURL {
    return [NSBundle.mainBundle.privateFrameworksURL URLByAppendingPathComponent:@"UnityFramework.framework"];
}

- (BOOL)isAvailable {
    return [NSFileManager.defaultManager fileExistsAtPath:self.frameworkURL.path];
}

- (BOOL)startWithWindow:(UIWindow *)window {
    if (_hasStarted || !window.windowScene) return NO;
    NSBundle *bundle = [NSBundle bundleWithURL:self.frameworkURL];
    NSError *error = nil;
    if (!bundle || (!bundle.loaded && ![bundle loadAndReturnError:&error])) {
        NSLog(@"[Vehicle Unity] Framework load failed: %@", error.localizedDescription);
        return NO;
    }
    Class<UnityFrameworkAPI> principal = bundle.principalClass;
    if (![principal respondsToSelector:@selector(getInstance)]) return NO;
    _framework = [principal getInstance];
    if (!_framework || ![_framework respondsToSelector:@selector(runEmbeddedWithArgc:argv:appLaunchOpts:)] ||
        ![_framework respondsToSelector:@selector(sendMessageToGOWithName:functionName:message:)] ||
        _framework.appController) return NO;
    _hasStarted = YES;
    _nativeWindow = window;
    const struct mach_header *executable = _dyld_get_image_header(0);
    if (executable && executable->magic == MH_MAGIC_64) {
        [_framework setExecuteHeader:reinterpret_cast<const struct mach_header_64 *>(executable)];
    }
    [_framework setDataBundleId:bundle.bundleIdentifier.UTF8String];
    [_framework registerFrameworkListener:self];
    [_framework runEmbeddedWithArgc:*_NSGetArgc() argv:*_NSGetArgv() appLaunchOpts:@{}];

    UIWindow *unityWindow = _framework.appController.window;
    // UIKit owns the two windows. The Unity root controller stays where Unity created it.
    if (!unityWindow || unityWindow == window ||
        (unityWindow.windowScene && unityWindow.windowScene != window.windowScene)) {
        [_framework pause:true];
        [window makeKeyAndVisible];
        return NO;
    }
    if (!unityWindow.windowScene) unityWindow.windowScene = window.windowScene;
    unityWindow.userInteractionEnabled = NO;
    unityWindow.accessibilityElementsHidden = YES;
    unityWindow.hidden = YES;
    _unityWindow = unityWindow;
    // Keep the player advancing until the first managed Ready event arrives.
    unityWindow.windowLevel = window.windowLevel - 1;
    unityWindow.hidden = NO;
    [window makeKeyAndVisible];
    [window.rootViewController setNeedsStatusBarAppearanceUpdate];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(appWillResign:) name:UIApplicationWillResignActiveNotification object:nil];
    [center addObserver:self selector:@selector(appDidBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(appWillForeground:) name:UIApplicationWillEnterForegroundNotification object:nil];
    [center addObserver:self selector:@selector(appDidActivate:) name:UIApplicationDidBecomeActiveNotification object:nil];
    return YES;
}

- (BOOL)setPresenting:(BOOL)presenting {
    UIWindow *window = _nativeWindow;
    UIWindow *unityWindow = _unityWindow;
    UIView *rootView = window.rootViewController.view;
    if (!window || !unityWindow || !rootView || window.windowScene != unityWindow.windowScene) return NO;
    if (presenting) {
        if (!_presenting) {
            _nativeWindowColor = window.backgroundColor;
            _nativeViewColor = rootView.backgroundColor;
            _nativeWindowWasOpaque = window.opaque;
            _nativeViewWasOpaque = rootView.opaque;
            window.backgroundColor = UIColor.clearColor;
            rootView.backgroundColor = UIColor.clearColor;
            window.opaque = NO;
            rootView.opaque = NO;
        }
        // Keep Unity below the native window, including after Unity resumes its player.
        unityWindow.windowLevel = window.windowLevel - 1;
        unityWindow.hidden = NO;
        if (!window.isKeyWindow) [window makeKeyAndVisible];
    } else if (_presenting) {
        window.backgroundColor = _nativeWindowColor;
        rootView.backgroundColor = _nativeViewColor;
        window.opaque = _nativeWindowWasOpaque;
        rootView.opaque = _nativeViewWasOpaque;
    }
    _presenting = presenting;
    return YES;
}

- (void)setPaused:(BOOL)paused {
    if (!_hasStarted) return;
    _paused = paused;
    if (paused) [self setPresenting:NO];
    UIWindow *window = _nativeWindow;
    if (!paused && window) _unityWindow.windowLevel = window.windowLevel - 1;
    _unityWindow.hidden = paused;
    [_framework pause:paused];
    if (!paused && window && !window.isKeyWindow) [window makeKeyAndVisible];
}

- (void)send:(NSString *)json {
    [_framework sendMessageToGOWithName:"VehicleRenderBridge" functionName:"Receive" message:json.UTF8String];
}

- (void)unload {
    [self setPresenting:NO];
    [_framework unloadApplication];
}

- (void)appWillResign:(NSNotification *)event {
    [_framework.appController applicationWillResignActive:UIApplication.sharedApplication];
}

- (void)appDidBackground:(NSNotification *)event {
    [_framework.appController applicationDidEnterBackground:UIApplication.sharedApplication];
}

- (void)appWillForeground:(NSNotification *)event {
    [_framework.appController applicationWillEnterForeground:UIApplication.sharedApplication];
    if (_presenting) [self setPresenting:YES];
}

- (void)appDidActivate:(NSNotification *)event {
    [_framework.appController applicationDidBecomeActive:UIApplication.sharedApplication];
    if (_paused) {
        // Unity can unhide its own window on reactivation, even in 2D mode.
        [_framework pause:true];
        _unityWindow.hidden = YES;
        if (_nativeWindow && !_nativeWindow.isKeyWindow) [_nativeWindow makeKeyAndVisible];
    }
    if (_presenting) [self setPresenting:YES];
}

- (void)unityDidUnload:(NSNotification *)notification {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_framework unregisterFrameworkListener:self];
    [NSNotificationCenter.defaultCenter postNotificationName:@"K5UnityStopped" object:nil];
}

- (void)unityDidQuit:(NSNotification *)notification {
    [self unityDidUnload:notification];
}
@end
