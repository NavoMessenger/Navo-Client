#import <FlutterMacOS/FlutterMacOS.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// CPU-backed Flutter texture that accepts tightly-packed I420 frames from
/// ntgcalls (or local camera capture) and presents them as BGRA pixel buffers.
@interface CallVideoTexture : NSObject <FlutterTexture>

@property(nonatomic, readonly) int64_t textureId;
@property(nonatomic, readonly) int width;
@property(nonatomic, readonly) int height;

- (instancetype)initWithRegistry:(NSObject<FlutterTextureRegistry>*)registry;
/// Returns YES when the display size (after rotation) changed vs the previous frame.
- (BOOL)updateWithI420:(const uint8_t*)data
                  size:(int)size
                 width:(int)width
                height:(int)height
              rotation:(int)rotation;
- (void)dispose;

@end

NS_ASSUME_NONNULL_END
