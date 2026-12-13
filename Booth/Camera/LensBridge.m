#import "LensBridge.h"
#import <objc/message.h>

static NSString *const kSupported = @"isManualFramingSupported";
static NSString *const kUltraWide = @"hasUltraWideCamera";
static NSString *const kLens = @"manualFramingDeviceType";
static NSString *const kZoom = @"videoZoomFactor";
static NSString *const kZoomLimits = @"zoomFactorConstantsByManualFramingDeviceType";
static NSString *const kSetZoom = @"setVideoZoomFactor:";
static NSString *const kSetLens = @"setManualFramingDeviceType:deviceID:";

/// Reads a property by name. Nil if the camera has no such property or reading it fails.
static id BoothRead(AVCaptureDevice *device, NSString *key) {
    if (![device respondsToSelector:NSSelectorFromString(key)]) { return nil; }
    @try {
        return [device valueForKey:key];
    } @catch (NSException *exception) {
        return nil;
    }
}

static NSNumber *BoothReadNumber(AVCaptureDevice *device, NSString *key) {
    id value = BoothRead(device, key);
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

@implementation BoothLens

+ (BOOL)isOfferedByDevice:(AVCaptureDevice *)device {
    if (!BoothReadNumber(device, kSupported).boolValue) { return NO; }
    return [device respondsToSelector:NSSelectorFromString(kSetZoom)]
        && [device respondsToSelector:NSSelectorFromString(kZoom)]
        && [device respondsToSelector:NSSelectorFromString(kLens)];
}

+ (BOOL)hasUltraWideLens:(AVCaptureDevice *)device {
    return BoothReadNumber(device, kUltraWide).boolValue
        && [[device class] respondsToSelector:NSSelectorFromString(kSetLens)];
}

+ (NSInteger)lensOfDevice:(AVCaptureDevice *)device {
    return BoothReadNumber(device, kLens).integerValue;
}

+ (double)zoomFactorOfDevice:(AVCaptureDevice *)device {
    return BoothReadNumber(device, kZoom).doubleValue;
}

+ (double)maxZoomFactorForLens:(NSInteger)lens device:(AVCaptureDevice *)device {
    id limits = BoothRead(device, kZoomLimits);
    if (![limits isKindOfClass:NSDictionary.class]) { return 0; }
    id forLens = [(NSDictionary *)limits objectForKey:@(lens)];
    if (![forLens isKindOfClass:NSDictionary.class]) { return 0; }
    id max = [(NSDictionary *)forLens objectForKey:@"MaxValue"];
    return [max isKindOfClass:NSNumber.class] ? [(NSNumber *)max doubleValue] : 0;
}

+ (BOOL)setLens:(NSInteger)lens zoomFactor:(double)factor device:(AVCaptureDevice *)device {
    if (![self isOfferedByDevice:device] || !(factor >= 1)) { return NO; }
    BOOL locked = NO;
    @try {
        if ([self lensOfDevice:device] != lens) {
            Class deviceClass = [device class];
            SEL setLens = NSSelectorFromString(kSetLens);
            if (![deviceClass respondsToSelector:setLens]) { return NO; }
            ((void (*)(Class, SEL, long long, NSString *))objc_msgSend)(deviceClass, setLens, (long long)lens, device.uniqueID);
        }
        double max = [self maxZoomFactorForLens:lens device:device];
        if (max >= 1 && factor > max) { factor = max; }
        NSError *error = nil;
        if (![device lockForConfiguration:&error]) { return NO; }
        locked = YES;
        ((void (*)(id, SEL, double))objc_msgSend)(device, NSSelectorFromString(kSetZoom), factor);
        return YES;
    } @catch (NSException *exception) {
        NSLog(@"Booth: the camera refused a lens change: %@", exception.reason);
        return NO;
    } @finally {
        if (locked) { [device unlockForConfiguration]; }
    }
}

@end
