#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Full-size photos from an iPhone used as a Continuity Camera.
///
/// The iPhone sends the Mac video of at most 1920 by 1440, and lists no larger photo size. Apple's 2022 talk on
/// Continuity Camera says a Mac app gets photos of up to 12 megapixels by turning on high resolution capture:
/// first on the photo output, before the session runs, then in each photo's settings. Both switches are marked
/// deprecated in favour of `maxPhotoDimensions`, which only offers the sizes listed. So they are set here, where
/// an Objective-C exception can be caught: a macOS that refuses them leaves Booth taking photos as before.
@interface BoothPhoneStills : NSObject

/// Turns high resolution capture on or off for the output. Returns whether it is on afterwards.
+ (BOOL)setEnabled:(BOOL)enabled onOutput:(AVCapturePhotoOutput *)output;

/// Asks for a high resolution photo in these settings. Returns NO if the settings refused it.
+ (BOOL)askForHighResolution:(AVCapturePhotoSettings *)settings;

/// Starts taking the photo. Returns nil once it has started, or the reason the output refused the settings.
+ (nullable NSString *)captureWithOutput:(AVCapturePhotoOutput *)output
                                settings:(AVCapturePhotoSettings *)settings
                                delegate:(id<AVCapturePhotoCaptureDelegate>)delegate;

@end

NS_ASSUME_NONNULL_END
