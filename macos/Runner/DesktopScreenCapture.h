#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^DesktopScreenFrameHandler)(NSData* i420, int width, int height,
                                          int rotation, int64_t timestampMs);

/// One shareable display or window (id is opaque; pass back to start).
@interface DesktopScreenSource : NSObject
@property(nonatomic, copy) NSString* sourceId;
@property(nonatomic, copy) NSString* name;
@property(nonatomic, assign) BOOL isDisplay;
@end

/// ScreenCaptureKit capture → tightly-packed I420 @ 1280×720 for ntgcalls
/// EXTERNAL camera track (1:1 call screen share replaces the camera).
@interface DesktopScreenCapture : NSObject

@property(atomic, copy, nullable) DesktopScreenFrameHandler onFrame;
@property(nonatomic, readonly) BOOL isRunning;

+ (void)listSourcesWithCompletion:(void (^)(NSArray<DesktopScreenSource*>* sources,
                                            NSError* _Nullable error))completion;

+ (void)previewSourceId:(NSString*)sourceId width:(int)width
             completion:(void (^)(NSData* _Nullable png, NSError* _Nullable error))completion;

- (void)startWithSourceId:(NSString*)sourceId
               completion:(void (^)(NSError* _Nullable error))completion;
- (void)stop;
- (void)stopWithCompletion:(dispatch_block_t)completion;

@end

NS_ASSUME_NONNULL_END
