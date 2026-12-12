#pragma once
#include <flutter/texture_registrar.h>
#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <vector>
#include "call_video_frame_converter.h"
class CallVideoTexture {
  struct RasterState {
    std::mutex mutex;
    std::atomic<bool> disposed{false};
    std::shared_ptr<std::vector<uint8_t>> frame;
    int width = 0;
    int height = 0;
    FlutterDesktopPixelBuffer pixel_buffer{};
  };
 public:
  explicit CallVideoTexture(flutter::TextureRegistrar* registrar)
      : registrar_(registrar) {
    texture_ = std::make_unique<flutter::TextureVariant>(flutter::PixelBufferTexture(
        [state = state_](size_t /*width*/, size_t /*height*/) -> const FlutterDesktopPixelBuffer* {
          std::lock_guard<std::mutex> lock(state->mutex);
          if (state->disposed || !state->frame || state->frame->empty() || state->width <= 0 || state->height <= 0) {
            return nullptr;
          }
          // Keep the buffer alive until Flutter invokes release_callback.
          auto* hold = new std::shared_ptr<std::vector<uint8_t>>(state->frame);
          state->pixel_buffer.buffer = state->frame->data();
          state->pixel_buffer.width = static_cast<size_t>(state->width);
          state->pixel_buffer.height = static_cast<size_t>(state->height);
          state->pixel_buffer.release_context = hold;
          state->pixel_buffer.release_callback = [](void* ctx) {
            delete static_cast<std::shared_ptr<std::vector<uint8_t>>*>(ctx);
          };
          return &state->pixel_buffer;
        }));
    texture_id_ = registrar_->RegisterTexture(texture_.get());
  }

  ~CallVideoTexture() {
    state_->disposed = true;
    if (registrar_ && texture_id_ >= 0) {
      // Flutter unregisters on its raster thread. Both the callback and its
      // TextureVariant must outlive that asynchronous acknowledgement.
      auto texture = std::shared_ptr<flutter::TextureVariant>(std::move(texture_));
      registrar_->UnregisterTexture(texture_id_, [texture]() {});
    }
  }

  int64_t texture_id() const { return texture_id_; }

  /// Returns true when the display size (after rotation) changed.
  bool UpdateI420(const uint8_t* data, int size, int width, int height, int rotation) {
    if (!data || width <= 0 || height <= 0 || state_->disposed.load()) return false;
    int out_w = width;
    int out_h = height;
    if (rotation == 90 || rotation == 270) {
      out_w = height;
      out_h = width;
    }
    if (size < 0) return false;

    auto converted = std::make_shared<std::vector<uint8_t>>();
    if (out_w == width && out_h == height) {
      if (!ConvertCallI420ToRgba(data, static_cast<size_t>(size), width, height,
                                converted.get())) return false;
    } else {
      std::vector<uint8_t> tmp;
      if (!ConvertCallI420ToRgba(data, static_cast<size_t>(size), width, height,
                                &tmp)) return false;
      converted->resize(static_cast<size_t>(out_w) * out_h * 4);
      for (int row = 0; row < height; ++row) {
        for (int col = 0; col < width; ++col) {
          int dst_row;
          int dst_col;
          if (rotation == 90) {
            dst_row = col;
            dst_col = height - 1 - row;
          } else {
            dst_row = width - 1 - col;
            dst_col = row;
          }
          const size_t src_i = (static_cast<size_t>(row) * width + col) * 4;
          const size_t dst_i = (static_cast<size_t>(dst_row) * out_w + dst_col) * 4;
          (*converted)[dst_i] = tmp[src_i];
          (*converted)[dst_i + 1] = tmp[src_i + 1];
          (*converted)[dst_i + 2] = tmp[src_i + 2];
          (*converted)[dst_i + 3] = 255;
        }
      }
    }
    bool size_changed = false;
    {
      std::lock_guard<std::mutex> lock(state_->mutex);
      if (state_->disposed) return false;
      size_changed = (state_->width != out_w || state_->height != out_h);
      state_->frame = std::move(converted);
      state_->width = out_w;
      state_->height = out_h;
    }
    if (!state_->disposed.load()) {
      registrar_->MarkTextureFrameAvailable(texture_id_);
    }
    return size_changed;
  }

  int width() const { std::lock_guard<std::mutex> lock(state_->mutex); return state_->width; }
  int height() const { std::lock_guard<std::mutex> lock(state_->mutex); return state_->height; }

 private:
  flutter::TextureRegistrar* registrar_;
  std::unique_ptr<flutter::TextureVariant> texture_;
  int64_t texture_id_ = -1;
  std::shared_ptr<RasterState> state_ = std::make_shared<RasterState>();
};


