// Standalone macOS integration test. Link the MDK framework and compile this
// translation unit alone so it exercises the same dispatcher as the plugin.
#include "../../packages/fvp/lib/src/callbacks.cpp"
#include <cassert>
#include <mach/mach.h>

static unsigned threadCount() {
    thread_act_array_t threads;
    mach_msg_type_number_t count = 0;
    const auto result = task_threads(mach_task_self(), &threads, &count);
    assert(result == KERN_SUCCESS);
    for (unsigned i = 0; i < count; ++i)
        mach_port_deallocate(mach_task_self(), threads[i]);
    vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(threads),
                  count * sizeof(thread_t));
    return count;
}

static void submit(fvp::FrameReadbackBuffer& buffer) {
    constexpr int w = 1280, h = 720;
    std::vector<uint8_t> bytes(w * h * 3 / 2, 128);
    const uint8_t* data[] = {bytes.data(), bytes.data() + w*h, bytes.data() + w*h*5/4};
    int stride[] = {w, w/2, w/2};
    mdk::VideoFrame frame(w, h, mdk::PixelFormat::YUV420P, stride, data);
    for (int i = 0; i < 12; ++i)
        frameConversionWorker().convertFrame(buffer, frame, *buffer.conversion());
}

int main() {
    const auto baseline = threadCount();
    fvp::FrameReadbackBuffer buffer;
    buffer.setBounds(720, 720);
    std::shared_ptr<const fvp::ReadbackFrame> held;
    for (int cycle = 1; cycle <= 2; ++cycle) {
        std::thread first(submit, std::ref(buffer));
        std::thread second(submit, std::ref(buffer));
        first.join();
        second.join();
        const auto frame = buffer.snapshot().frame;
        assert(frame && frame->width == 720 && frame->height == 405);
        assert(frame->sequence == cycle * 24);
        if (held) assert(frame->bytes == held->bytes);
        held = frame;
        const auto active = threadCount();
        assert(active > baseline);
        for (int i = 0; i < 100 && threadCount() > baseline; ++i)
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
        const auto idle = threadCount();
        std::cout << "cycle=" << cycle << " baseline=" << baseline
                  << " converting=" << active << " idle=" << idle << std::endl;
        assert(idle == baseline);
    }
}
