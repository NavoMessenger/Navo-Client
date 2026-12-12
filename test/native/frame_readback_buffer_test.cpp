#include "../../packages/fvp/lib/src/frame_readback_buffer.h"
#include <algorithm>
#include <cassert>
#include <thread>

int main() {
    {
        const auto landscape = fvp::boundedFrameSize(3840, 2160, 720, 720);
        assert(landscape.first == 720 && landscape.second == 405);
        const auto portrait = fvp::boundedFrameSize(2160, 3840, 720, 720);
        assert(portrait.first == 405 && portrait.second == 720);
        assert(fvp::boundedFrameSize(32, 64, 720, 720) == std::make_pair(32, 64));
        fvp::FrameReadbackBuffer bounded;
        const auto oldGeneration = *bounded.generation();
        bounded.setBounds(720, 720);
        auto config = *bounded.conversion();
        assert(config.maxWidth == 720 && config.maxHeight == 720);
        assert(config.generation != oldGeneration);
        auto frame = bounded.acquire(landscape.first, landscape.second, config.generation);
        const auto bytes = frame->bytes.capacity();
        assert(bytes >= 720U * 405U * 4U && bytes < 2U * 1024U * 1024U);
        assert(bounded.allocatedBytes() == bytes);
        assert(!bounded.publish(frame, oldGeneration));
        assert(bounded.publish(frame, config.generation));
        frame.reset();
        auto reader = bounded.snapshot();
        bounded.setBounds(256, 256);
        assert(!bounded.snapshot().frame);
        assert(bounded.allocatedBytes() == bytes); // Live reader still owns pixels.
        reader = {};
        assert(bounded.allocatedBytes() == 0); // A retired reader must not refill the pool.
        assert(!bounded.acquire(landscape.first, landscape.second, config.generation));
    }
    fvp::FrameReadbackBuffer store;
    assert(!store.snapshot().frame);
    auto generation = *store.generation();
    auto first = store.acquire(2, 3, generation);
    std::fill(first->bytes.begin(), first->bytes.end(), 17);
    auto* firstAddress = first.get();
    assert(store.publish(std::move(first), generation));
    auto reader = store.snapshot();
    assert(reader.frame->sequence == 1);
    assert(reader.frame->width == 2 && reader.frame->height == 3);
    auto duplicate = store.snapshot(1);
    assert(duplicate.unchanged && !duplicate.frame);
    assert(!store.snapshot(0).unchanged); // Legacy reads always deliver pixels.
    auto second = store.acquire(2, 3, generation);
    std::fill(second->bytes.begin(), second->bytes.end(), 29);
    assert(store.publish(std::move(second), generation));
    auto busy = store.acquire(2, 3, generation);
    assert(busy.get() != firstAddress); // The reader still owns the old buffer.
    busy.reset();
    assert(reader.frame->bytes.front() == 17);
    reader = {};
    auto reused = store.acquire(2, 3, generation);
    assert(reused.get() == firstAddress); // Safe reuse after reader release.
    assert(store.publish(std::move(reused), generation));
    assert(store.snapshot().frame->sequence == 3);
    store.setUpscalingEnabled(false);
    assert(!store.snapshot().upscale);

    auto stale = store.acquire(1, 1, generation);
    store.clear();
    assert(!store.publish(std::move(stale), generation));
    assert(store.allocatedBytes() == 0);
    assert(!store.snapshot(3).unchanged);
    generation = *store.generation();
    assert(store.publish(store.acquire(1, 1, generation), generation));
    assert(store.snapshot().frame->sequence == 4); // No ABA on clear/replay.
    auto held = store.snapshot();
    store.setEnabled(false);
    assert(!store.generation());
    assert(!store.snapshot().frame);
    assert(held.frame->sequence == 4); // Late readers remain memory-safe.
    held = {};
    assert(store.allocatedBytes() == 0);
    store.setEnabled(true);
    assert(!store.acquire(1, 1, generation));
    generation = *store.generation();

    std::thread writer([&] {
        for (int i = 0; i < 2000; ++i) {
            auto frame = store.acquire(8, 8, generation);
            std::fill(frame->bytes.begin(), frame->bytes.end(), i % 256);
            assert(store.publish(std::move(frame), generation));
        }
    });
    for (int i = 0; i < 2000; ++i) {
        const auto snapshot = store.snapshot();
        if (!snapshot.frame) continue;
        const auto& bytes = snapshot.frame->bytes;
        assert(std::all_of(bytes.begin(), bytes.end(),
            [&](uint8_t value) { return value == bytes.front(); }));
    }
    writer.join();
}
