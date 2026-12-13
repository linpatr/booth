#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The camera's own framing: which lens an iPhone uses, and how far it zooms that lens.
///
/// macOS has these controls, and the video menu in the menu bar uses them, but it does not publish them for
/// Mac apps: the AVFoundation header marks them unavailable on macOS. So they are called here by name. Every
/// call first checks that the camera still answers it and runs where an Objective-C exception can be caught,
/// so a macOS that changes or drops them leaves Booth with its own enlarging zoom and nothing else changes.
///
/// The setting belongs to the camera, not to Booth: other apps see the same lens and zoom, and it stays as
/// it was left.
@interface BoothLens : NSObject

/// Whether this camera lets its framing be set by hand.
+ (BOOL)isOfferedByDevice:(AVCaptureDevice *)device;

/// Whether the camera also has an ultra wide lens to switch to.
+ (BOOL)hasUltraWideLens:(AVCaptureDevice *)device;

/// The lens in use: 1 for the main lens, 2 for the ultra wide. 0 if it cannot be read.
+ (NSInteger)lensOfDevice:(AVCaptureDevice *)device;

/// How far the lens in use is zoomed, 1 being that lens's whole picture. 0 if it cannot be read.
+ (double)zoomFactorOfDevice:(AVCaptureDevice *)device;

/// The furthest the given lens zooms. 0 if it cannot be read.
+ (double)maxZoomFactorForLens:(NSInteger)lens device:(AVCaptureDevice *)device;

/// Switches to the lens if needed and zooms it. Returns NO, changing as little as it can, if anything fails.
+ (BOOL)setLens:(NSInteger)lens zoomFactor:(double)factor device:(AVCaptureDevice *)device;

@end

NS_ASSUME_NONNULL_END
