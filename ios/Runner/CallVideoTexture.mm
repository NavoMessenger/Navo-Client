#import "CallVideoTexture.h"

#include <mutex>
#include <vector>

@implementation CallVideoTexture {
  NSObject<FlutterTextureRegistry>* _registry;
  CVPixelBufferRef _pixelBuffer;
  std::mutex _mutex;
  std::vector<uint8_t> _bgra;
  std::vector<uint8_t> _rotScratch;
  int _width;
  int _height;
  int64_t _textureId;
  BOOL _disposed;
}

- (instancetype)initWithRegistry:(NSObject<FlutterTextureRegistry>*)registry {
  self = [super init];
  if (!self) return nil;
  _registry = registry;
  _pixelBuffer = nullptr;
  _width = 0;
  _height = 0;
  _disposed = NO;
  _textureId = [registry registerTexture:self];
  return self;
}

- (int64_t)textureId {
  return _textureId;
}

- (int)width {
  return _width;
}

- (int)height {
  return _height;
}

- (void)dispose {
  if (_disposed) return;
  _disposed = YES;
  [_registry unregisterTexture:_textureId];
  std::lock_guard<std::mutex> lock(_mutex);
  if (_pixelBuffer) {
    CVPixelBufferRelease(_pixelBuffer);
    _pixelBuffer = nullptr;
  }
}

- (void)dealloc {
  [self dispose];
}

- (void)ensurePixelBufferLockedWidth:(int)width height:(int)height {
  if (_pixelBuffer && _width == width && _height == height) return;
  if (_pixelBuffer) {
    CVPixelBufferRelease(_pixelBuffer);
    _pixelBuffer = nullptr;
  }
  NSDictionary* attrs = @{
    (id)kCVPixelBufferCGImageCompatibilityKey : @YES,
    (id)kCVPixelBufferCGBitmapContextCompatibilityKey : @YES,
    (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
  };
  CVReturn rc = CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                    kCVPixelFormatType_32BGRA,
                                    (__bridge CFDictionaryRef)attrs, &_pixelBuffer);
  if (rc != kCVReturnSuccess) {
    _pixelBuffer = nullptr;
    return;
  }
  _width = width;
  _height = height;
  _bgra.resize(static_cast<size_t>(width) * height * 4);
}

static inline uint8_t ClampByte(int v) {
  if (v < 0) return 0;
  if (v > 255) return 255;
  return static_cast<uint8_t>(v);
}

static void I420ToBGRA(const uint8_t* src, int width, int height, uint8_t* dst) {
  const int ySize = width * height;
  const int cSize = ySize / 4;
  const uint8_t* yPlane = src;
  const uint8_t* uPlane = src + ySize;
  const uint8_t* vPlane = src + ySize + cSize;
  for (int row = 0; row < height; ++row) {
    for (int col = 0; col < width; ++col) {
      const int y = yPlane[row * width + col];
      const int u = uPlane[(row / 2) * (width / 2) + (col / 2)] - 128;
      const int v = vPlane[(row / 2) * (width / 2) + (col / 2)] - 128;
      const int c = y - 16;
      const int d = u;
      const int e = v;
      const int r = ClampByte((298 * c + 409 * e + 128) >> 8);
      const int g = ClampByte((298 * c - 100 * d - 208 * e + 128) >> 8);
      const int b = ClampByte((298 * c + 516 * d + 128) >> 8);
      const size_t i = (static_cast<size_t>(row) * width + col) * 4;
      dst[i + 0] = static_cast<uint8_t>(b);
      dst[i + 1] = static_cast<uint8_t>(g);
      dst[i + 2] = static_cast<uint8_t>(r);
      dst[i + 3] = 255;
    }
  }
}

- (BOOL)updateWithI420:(const uint8_t*)data
                  size:(int)size
                 width:(int)width
                height:(int)height
              rotation:(int)rotation {
  if (!data || width <= 0 || height <= 0) return NO;
  // Apply 90/270 by swapping display size; pixels stay as delivered (caller
  // should bake rotation for outgoing frames; remote may carry rotation).
  int outW = width;
  int outH = height;
  if (rotation == 90 || rotation == 270) {
    outW = height;
    outH = width;
  }
  const int needed = width * height + 2 * ((width * height) / 4);
  if (size < needed) return NO;

  BOOL sizeChanged = NO;
  {
    std::lock_guard<std::mutex> lock(_mutex);
    if (_disposed) return NO;
    sizeChanged = (_width != outW || _height != outH);
    [self ensurePixelBufferLockedWidth:outW height:outH];
    if (!_pixelBuffer) return NO;
    // For rotated remote frames without a full rotate pass, still convert at
    // source size into a matching buffer when rotation is 0/180.
    if (outW == width && outH == height) {
      I420ToBGRA(data, width, height, _bgra.data());
    } else {
      // Simple transpose+convert for 90/270 so PiP/fullscreen stay upright.
      _rotScratch.resize(static_cast<size_t>(width) * height * 4);
      I420ToBGRA(data, width, height, _rotScratch.data());
      for (int row = 0; row < height; ++row) {
        for (int col = 0; col < width; ++col) {
          int dstRow;
          int dstCol;
          if (rotation == 90) {
            dstRow = col;
            dstCol = height - 1 - row;
          } else {
            dstRow = width - 1 - col;
            dstCol = row;
          }
          const size_t srcI = (static_cast<size_t>(row) * width + col) * 4;
          const size_t dstI = (static_cast<size_t>(dstRow) * outW + dstCol) * 4;
          _bgra[dstI] = _rotScratch[srcI];
          _bgra[dstI + 1] = _rotScratch[srcI + 1];
          _bgra[dstI + 2] = _rotScratch[srcI + 2];
          _bgra[dstI + 3] = 255;
        }
      }
    }
    CVPixelBufferLockBaseAddress(_pixelBuffer, 0);
    uint8_t* base = static_cast<uint8_t*>(CVPixelBufferGetBaseAddress(_pixelBuffer));
    const size_t stride = CVPixelBufferGetBytesPerRow(_pixelBuffer);
    for (int row = 0; row < outH; ++row) {
      memcpy(base + row * stride, _bgra.data() + static_cast<size_t>(row) * outW * 4,
             static_cast<size_t>(outW) * 4);
    }
    CVPixelBufferUnlockBaseAddress(_pixelBuffer, 0);
  }
  if (!_disposed) {
    [_registry textureFrameAvailable:_textureId];
  }
  return sizeChanged;
}

- (CVPixelBufferRef _Nullable)copyPixelBuffer {
  std::lock_guard<std::mutex> lock(_mutex);
  if (!_pixelBuffer) return nullptr;
  return CVPixelBufferRetain(_pixelBuffer);
}

@end
