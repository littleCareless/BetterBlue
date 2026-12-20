#import <Foundation/Foundation.h>

extern "C" void K5VehicleRenderEmit(const char *json) {
    if (!json) return;
    NSString *message = [NSString stringWithUTF8String:json];
    if (!message) return;
    // Deliver on the native UI actor even if a future render callback changes thread.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:@"K5UnityVehicleEvent" object:message];
    });
}
