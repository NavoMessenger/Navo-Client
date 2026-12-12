#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^DesktopCameraFrameHandler)(NSData* i420, int width, int height,
                                          int rotation, int64_t timestampMs);

/// AVFoundation camera capture that emits tightly-packed I420 frames for
/// ntgcalls EXTERNAL video + local Flutter Texture preview.
@interface DesktopCameraCapture : NSObject

@property(nonatomic, readonly) BOOL isFront;
@property(nonatomic, copy, nullable) DesktopCameraFrameHandler onFrame;

- (void)startFront:(BOOL)front;
- (void)stop;
- (void)switchCamera;

@end

NS_ASSUME_NONNULL_END
