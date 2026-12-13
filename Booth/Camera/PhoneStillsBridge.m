#import "PhoneStillsBridge.h"

// The two switches are deprecated, not removed: they are what Apple's Continuity Camera talk names.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

@implementation BoothPhoneStills

+ (BOOL)setEnabled:(BOOL)enabled onOutput:(AVCapturePhotoOutput *)output {
    @try {
        if (output.isHighResolutionCaptureEnabled != enabled) {
            output.highResolutionCaptureEnabled = enabled;
        }
        return output.isHighResolutionCaptureEnabled;
    } @catch (NSException *exception) {
        return NO;
    }
}

+ (BOOL)askForHighResolution:(AVCapturePhotoSettings *)settings {
    @try {
        settings.highResolutionPhotoEnabled = YES;
        return settings.isHighResolutionPhotoEnabled;
    } @catch (NSException *exception) {
        return NO;
    }
}

+ (nullable NSString *)captureWithOutput:(AVCapturePhotoOutput *)output
                                settings:(AVCapturePhotoSettings *)settings
                                delegate:(id<AVCapturePhotoCaptureDelegate>)delegate {
    @try {
        [output capturePhotoWithSettings:settings delegate:delegate];
        return nil;
    } @catch (NSException *exception) {
        return exception.reason ?: exception.name;
    }
}

@end

#pragma clang diagnostic pop
