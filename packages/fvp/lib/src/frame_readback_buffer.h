#pragma once
#ifdef __cplusplus

#include <cstdint>
#include <cstddef>
#include <memory>
#include <mutex>
#include <optional>
#include <utility>
#include <vector>
#include <atomic>
#include <algorithm>
#include <cmath>

namespace fvp {
inline std::pair<int, int> boundedFrameSize(int width, int height, int maxWidth, int maxHeight) {
    if (width <= 0 || height <= 0) return {0, 0};
    if (maxWidth <= 0 || maxHeight <= 0) return {width, height};
    const auto scale = std::min({1.0, double(maxWidth) / width, double(maxHeight) / height});
    return {std::max(1, int(std::floor(width * scale))),
            std::max(1, int(std::floor(height * scale)))};
}

struct ReadbackFrame {
    // Published pixels use Flutter's premultiplied BGRA contract. Producer
    // conversion happens before publication; readers never mutate a snapshot.
    std::vector<uint8_t> bytes;
    int width = 0, height = 0;
    int64_t sequence = 0;
};

// Immutable reader snapshots keep copies and pixel processing outside the lock.
// A retired buffer is writable again only after its last reader has released it.
class FrameReadbackBuffer {
public:
    struct Conversion {
        uint64_t generation;
        int maxWidth, maxHeight;
    };
    std::optional<Conversion> conversion() const {
        std::lock_guard lock(mutex_);
        if (!enabled_) return std::nullopt;
        return Conversion{generation_, maxWidth_, maxHeight_};
    }

    void setBounds(int width, int height) {
        std::lock_guard lock(mutex_);
        width = std::max(0, width);
        height = std::max(0, height);
        if (maxWidth_ == width && maxHeight_ == height) return;
        maxWidth_ = width;
        maxHeight_ = height;
        ++generation_;
        clearPool();
        latest_.reset();
    }

    std::size_t allocatedBytes() const { return pool_->allocated.load(); }
    struct Snapshot {
        std::shared_ptr<const ReadbackFrame> frame;
        bool upscale = true;
        bool unchanged = false;
    };

    std::optional<uint64_t> generation() const {
        std::lock_guard lock(mutex_);
        if (!enabled_) return std::nullopt;
        return generation_;
    }

    std::shared_ptr<ReadbackFrame> acquire(int width, int height, uint64_t generation) {
        std::unique_ptr<ReadbackFrame> frame;
        {
            std::lock_guard lock(pool_->mutex);
            if (generation != pool_->generation) return {};
            if (!pool_->available.empty()) {
                frame = std::move(pool_->available.back());
                pool_->available.pop_back();
            }
        }
        if (!frame) frame = std::make_unique<ReadbackFrame>();
        const auto previousCapacity = frame->bytes.capacity();
        frame->bytes.resize(static_cast<std::size_t>(width) * height * 4U);
        pool_->allocated.fetch_add(frame->bytes.capacity() - previousCapacity);
        frame->width = width;
        frame->height = height;
        // Recycle through the pool mutex AFTER the last reader releases its
        // snapshot. Checking shared_ptr::use_count alone does not establish
        // a happens-before edge with that reader's last pixel access.
        return {frame.release(), [pool = pool_, generation](ReadbackFrame* released) {
            std::unique_ptr<ReadbackFrame> owner(released);
            std::lock_guard lock(pool->mutex);
            // A clear may occur while conversion or a reader still owns the
            // old pixels. Release that buffer instead of warming the new pool.
            if (generation == pool->generation &&
                owner->bytes.capacity() <= 4U * 1024U * 1024U &&
                pool->available.size() < 2)
                pool->available.push_back(std::move(owner));
            else
                pool->allocated.fetch_sub(owner->bytes.capacity());
        }};
    }

    bool publish(std::shared_ptr<ReadbackFrame> frame, uint64_t generation) {
        std::lock_guard lock(mutex_);
        if (!enabled_ || generation != generation_) return false;
        frame->sequence = ++sequence_;
        latest_ = std::move(frame);
        return true;
    }

    Snapshot snapshot(int64_t afterSequence = 0) const {
        std::lock_guard lock(mutex_);
        if (!latest_) return {};
        if (afterSequence > 0 && latest_->sequence == afterSequence)
            return {nullptr, upscale_, true};
        return {latest_, upscale_, false};
    }

    void clear() {
        std::lock_guard lock(mutex_);
        ++generation_;
        clearPool();
        latest_.reset();
    }

    void setEnabled(bool enabled) {
        std::lock_guard lock(mutex_);
        if (enabled_ == enabled) return;
        enabled_ = enabled;
        ++generation_;
        clearPool();
        latest_.reset();
    }

    void setUpscalingEnabled(bool enabled) {
        std::lock_guard lock(mutex_);
        upscale_ = enabled;
    }

private:
    mutable std::mutex mutex_;
    bool enabled_ = true, upscale_ = true;
    int maxWidth_ = 0, maxHeight_ = 0;
    uint64_t generation_ = 0;
    int64_t sequence_ = 0;
    struct Pool {
        std::mutex mutex;
        uint64_t generation = 0;
        std::vector<std::unique_ptr<ReadbackFrame>> available;
        std::atomic<std::size_t> allocated{0};
    };
    void clearPool() {
        std::lock_guard lock(pool_->mutex);
        pool_->generation = generation_;
        for (const auto& frame : pool_->available)
            pool_->allocated.fetch_sub(frame->bytes.capacity());
        pool_->available.clear();
    }
    std::shared_ptr<Pool> pool_ = std::make_shared<Pool>();
    std::shared_ptr<ReadbackFrame> latest_;
};
} // namespace fvp
#endif // __cplusplus
