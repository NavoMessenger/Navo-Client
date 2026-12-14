// Copyright 2022-2026 Wang Bin. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "mdk/Player.h"
#include <chrono>
#include <condition_variable>
#include <deque>
#include <cmath>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <iostream>
#include <thread>
#include <atomic>
#include <vector>
#include "dart_api_types.h"
#include "callbacks.h"
#include "frame_readback_buffer.h"
#include "frame_copy_pixels.h"
#include "prepare_callback_policy.h"
#if __has_include("version.h")
#include "version.h"
#endif

using namespace std;

class Player final: public mdk::Player
{
public:

    Player(int64_t handle)
        : mdk::Player(reinterpret_cast<mdkPlayerAPI*>(handle))
    {
    }

    std::atomic<int> callbackTypes{0};
    std::atomic<bool> reply[int(CallbackType::Count)] = {};
    bool dataReady[int(CallbackType::Count)] = {};
    CallbackReply data[int(CallbackType::Count)];
    mutex mtx[int(CallbackType::Count)];
    condition_variable cv[int(CallbackType::Count)];

    mdk::State oldState = mdk::State::Stopped;
    fvp::FrameReadbackBuffer readback;
};

// The callback bridge must not own a Player through a callback closure.  MDK
// can invoke a callback while it is tearing down a decoder; if that callback
// holds the last shared_ptr, Player::~Player() recursively enters MDK while
// the callback mutex is locked.  That is the deadlock seen in macOS
// stackshots (mdk.read -> player-release).
struct CallbackContext {
    explicit CallbackContext(Player* owner) : player(owner) {}

    Player* const player;
    mutex lifecycleMutex;
    condition_variable lifecycleCv;
    bool closing = false;
    size_t activeCallbacks = 0;
};

struct CallbackLease {
    shared_ptr<CallbackContext> context;
    Player* player = nullptr;

    explicit CallbackLease(const shared_ptr<CallbackContext>& value)
        : context(value)
    {
        if (!context)
            return;
        unique_lock lock(context->lifecycleMutex);
        if (context->closing)
            return;
        ++context->activeCallbacks;
        player = context->player;
    }

    CallbackLease(const CallbackLease&) = delete;
    CallbackLease& operator=(const CallbackLease&) = delete;

    ~CallbackLease()
    {
        if (!player)
            return;
        unique_lock lock(context->lifecycleMutex);
        if (context->activeCallbacks > 0)
            --context->activeCallbacks;
        if (context->closing && context->activeCallbacks == 0)
            context->lifecycleCv.notify_all();
    }

    explicit operator bool() const { return player != nullptr; }
};

struct PlayerEntry {
    shared_ptr<Player> player;
    shared_ptr<CallbackContext> context;
};

static unordered_map<int64_t, PlayerEntry> players;
static mutex playersMutex;
// Process totals only: no media handles, paths or timestamps.
static atomic<int64_t> frameCopyObserved{0};
static atomic<int64_t> frameCopySkipped{0};
static atomic<int64_t> frameCopyConverted{0};
static atomic<int64_t> frameCopyReads{0};
static atomic<int64_t> frameCopyPosted{0};
static atomic<int64_t> frameCopyUnchanged{0};

// MDK's AVFilter conversion pool is thread-local. Keep it on one worker
// across decoder/source switches. Wait for each conversion before returning
// from onFrame, preserving MDK's frame lifetime and prepare/readback ordering.
class FrameConversionWorker {
public:
    void convertFrame(fvp::FrameReadbackBuffer& readback, mdk::VideoFrame& frame,
                      fvp::FrameReadbackBuffer::Conversion conversion) {
        Job job{readback, frame, conversion};
        unique_lock lock(mutex_);
        if (!running_) {
            thread([this] { run(); }).detach();
            running_ = true;
        }
        pending_.push_back(&job);
        ready_.notify_one();
        job.finished.wait(lock, [&job] { return job.complete; });
    }

private:
    struct Job {
        fvp::FrameReadbackBuffer& readback;
        mdk::VideoFrame& frame;
        fvp::FrameReadbackBuffer::Conversion conversion;
        condition_variable finished{};
        bool complete = false;
    };

    void run() {
        unique_lock lock(mutex_);
        for (;;) {
            // Exiting releases MDK's thread-local filter graphs and their
            // FFmpeg pools. Serialize retirement with enqueue: a caller
            // either wakes this worker or starts its successor, never both.
            if (!ready_.wait_for(lock, chrono::seconds(3),
                                 [this] { return !pending_.empty(); })) {
                running_ = false;
                return;
            }
            auto* job = pending_.front();
            pending_.pop_front();
            lock.unlock();
            convert(*job);
            lock.lock();
            job->complete = true;
            job->finished.notify_one();
        }
    }

    static void convert(Job& job) {
        auto& readback = job.readback;
        const auto& conversion = job.conversion;
        if (readback.generation() != conversion.generation) return;

        const auto size = fvp::boundedFrameSize(job.frame.width(), job.frame.height(),
            conversion.maxWidth, conversion.maxHeight);
        if (size.first <= 0 || size.second <= 0) return;
        auto converted = job.frame.to(mdk::PixelFormat::BGRA, size.first, size.second);
        if (!converted || converted.width() <= 0 || converted.height() <= 0 ||
            !converted.bufferData() || converted.bytesPerLine() < converted.width() * 4)
            return;
        const auto width = converted.width();
        const auto height = converted.height();
        auto owned = readback.acquire(width, height, conversion.generation);
        if (!owned) return;
        fvp::copyPremultipliedBgra(owned->bytes.data(), converted.bufferData(),
                                  width, height, converted.bytesPerLine());
        if (readback.publish(std::move(owned), conversion.generation))
            frameCopyConverted.fetch_add(1, memory_order_relaxed);
    }

    mutex mutex_;
    bool running_ = false;
    condition_variable ready_;
    deque<Job*> pending_;
};

// Only the dispatcher has process lifetime. No join under a DLL loader lock.
static FrameConversionWorker& frameConversionWorker()
{
    static auto* const worker = new FrameConversionWorker;
    return *worker;
}

static void shutdownCallbackEntry(PlayerEntry entry)
{
    if (!entry.player || !entry.context)
        return;
    {
        lock_guard lifecycleLock(entry.context->lifecycleMutex);
        entry.context->closing = true;
    }
    entry.player->onFrame<mdk::VideoFrame>({});
    entry.player->callbackTypes.store(0, memory_order_release);
    for (int i = 0; i < (int)CallbackType::Count; ++i) {
        unique_lock lock(entry.player->mtx[i]);
        entry.player->cv[i].notify_all();
    }
    {
        unique_lock lock(entry.context->lifecycleMutex);
        entry.context->lifecycleCv.wait(lock, [&] {
            return entry.context->activeCallbacks == 0;
        });
    }
    entry.context.reset();
    entry.player.reset();
}

// global callbacks
static int gCallbackTypes = 0;

FVP_EXPORT
#if (__clang__ + 0)
__attribute__((disable_tail_calls))
//[[clang::disable_tail_calls]] // msvc: C5030 + C2220. clang 15: can not mix gnu and c++ attributes
#endif
void MdkSetKey(const char* key)
{
    if (!key)
        return;
    mdk::SetGlobalOption("MDK_KEY", key);
}

FVP_EXPORT void MdkCallbacksRegisterPort(int64_t handle, void* post_c_object, int64_t send_port)
{
    const auto postCObject = reinterpret_cast<bool(*)(Dart_Port, Dart_CObject*)>(post_c_object);
    if (!handle) { // global callbacks
        mdk::setLogHandler([=](mdk::LogLevel level, const char* logMsg){
            const auto type = int(CallbackType::Log);
            if (!(gCallbackTypes & (1 << type)))
                return;
            Dart_CObject t{
                .type = Dart_CObject_kInt64,
                .value = {
                    .as_int64 = type,
                }
            };
            Dart_CObject lv{
                .type = Dart_CObject_kInt64,
                .value = {
                    .as_int64 = (int64_t)level,
                }
            };
            Dart_CObject txt{
                .type = Dart_CObject_kString,
                .value = {
                    .as_string = logMsg,
                }
            };
            Dart_CObject* arr[] = { &t, &lv, &txt };
            Dart_CObject msg {
                .type = Dart_CObject_kArray,
                .value = {
                    .as_array = {
                        .length = std::size(arr),
                        .values = arr,
                    },
                },
            };
            if (!postCObject(send_port, &msg)) {
                cout << __func__ << "postCObject error" << endl; // clog: dead log. why post error?
                return;
            }
        });
#ifdef FVP_VERSION
        clog << "fvp plugin version: " FVP_VERSION << endl;
#endif
        return;
    }
    auto player = make_shared<Player>(handle);
    auto context = make_shared<CallbackContext>(player.get());
    PlayerEntry previous;
    {
        lock_guard lock(playersMutex);
        const auto old = players.find(handle);
        if (old != players.end()) {
            previous = old->second;
            players.erase(old);
        }
        players[handle] = PlayerEntry{player, context};
    }
    // A repeated registration must not destroy the old callback owner while
    // an MDK thread is still inside a callback.
    shutdownCallbackEntry(previous);
    const auto tid = this_thread::get_id();

    weak_ptr<CallbackContext> wp = context;
    player->onFrame<mdk::VideoFrame>([wp](mdk::VideoFrame& frame, int) {
        auto context = wp.lock();
        CallbackLease callback(context);
        if (!callback || !frame)
            return 0;
        auto p = callback.player;
        frameCopyObserved.fetch_add(1, memory_order_relaxed);
        const auto conversion = p->readback.conversion();
        if (!conversion) {
            frameCopySkipped.fetch_add(1, memory_order_relaxed);
            return 0;
        }
        frameConversionWorker().convertFrame(p->readback, frame, *conversion);
        return 0;
    });
    player->onEvent([=](const mdk::MediaEvent& e){
        auto context = wp.lock();
        CallbackLease callback(context);
        if (!callback)
            return false;
        auto p = callback.player;
        const auto type = int(CallbackType::Event);
        if (!(p->callbackTypes.load(memory_order_acquire) & (1 << type)))
            return false;
        Dart_CObject t{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = type,
            }
        };
        Dart_CObject err{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = (int64_t)e.error,
            }
        };
        Dart_CObject cat{
            .type = Dart_CObject_kString,
            .value = {
                .as_string = e.category.data(),
            }
        };
        Dart_CObject detail{
            .type = Dart_CObject_kString,
            .value = {
                .as_string = e.detail.data(),
            }
        };
        Dart_CObject* arr[] = { &t, &err, &cat, &detail };
        Dart_CObject msg {
            .type = Dart_CObject_kArray,
            .value = {
                .as_array = {
                    .length = std::size(arr),
                    .values = arr,
                },
            },
        };
        if (!postCObject(send_port, &msg)) {
            clog << __func__ << __LINE__ << " postCObject error" << endl;
            return false;
        }
        return false;
    });

    player->onStateChanged([=](mdk::State s){
        auto context = wp.lock();
        CallbackLease callback(context);
        if (!callback)
            return;
        auto p = callback.player;
        const auto type = int(CallbackType::State);
        const auto oldValue = p->oldState;
        p->oldState = s;
        if (!(p->callbackTypes.load(memory_order_acquire) & (1 << type)))
            return;

        unique_lock lock(p->mtx[type]);
        p->dataReady[type] = false;

        Dart_CObject t{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = type,
            }
        };
        Dart_CObject v0{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = (int64_t)oldValue,
            }
        };
        Dart_CObject v1{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = (int64_t)s,
            }
        };
        Dart_CObject* arr[] = { &t, &v0, &v1 };
        Dart_CObject msg {
            .type = Dart_CObject_kArray,
            .value = {
                .as_array = {
                    .length = std::size(arr),
                    .values = arr,
                },
            }
        };
        if (!postCObject(send_port, &msg)) {
            clog << __func__ << __LINE__ << " postCObject error" << endl;
            return;
        }
        if (!p->reply[type].load(memory_order_acquire))
            return;
        if (tid == this_thread::get_id()) {// FIXME: can not convert dart non-static function to native function, and dart object has no address, so func(context, args) is impossible too
            clog << "main thread. won't wait callback" << endl;
            return;
        }
        p->cv[type].wait(lock, [=]{
            return p->dataReady[type] || !(p->callbackTypes.load(memory_order_acquire) & (1 << type));
        });
    });

    player->onMediaStatus([=](mdk::MediaStatus oldValue, mdk::MediaStatus newValue){
        auto context = wp.lock();
        CallbackLease callback(context);
        if (!callback)
            return false;
        auto p = callback.player;
        const auto type = int(CallbackType::MediaStatus);
        if (!(p->callbackTypes.load(memory_order_acquire) & (1 << type)))
            return true;

        unique_lock lock(p->mtx[type]);
        p->dataReady[type] = false;

        Dart_CObject t{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = type,
            }
        };
        Dart_CObject v0{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = (int64_t)oldValue,
            }
        };
        Dart_CObject v1{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = (int64_t)newValue,
            }
        };
        Dart_CObject* arr[] = { &t, &v0, &v1 };
        Dart_CObject msg {
            .type = Dart_CObject_kArray,
            .value = {
                .as_array = {
                    .length = std::size(arr),
                    .values = arr,
                },
            }
        };
        if (!postCObject(send_port, &msg)) {
            clog << __func__ << __LINE__ << "postCObject error" << endl;
            return true;
        }
        if (!p->reply[type].load(memory_order_acquire))
            return true;
        if (tid == this_thread::get_id()) {// FIXME: can not convert dart non-static function to native function, and dart object has no address, so func(context, args) is impossible too
            clog << "main thread. won't wait callback" << endl;
            return true;
        }
        p->cv[type].wait(lock, [=]{
            return p->dataReady[type] || !(p->callbackTypes.load(memory_order_acquire) & (1 << type));
        });
        return p->data[type].mediaStatus.ret;
    });

    player->onSubtitleText([=](double start, double end, const std::vector<std::string>& texts){
        auto context = wp.lock();
        CallbackLease callback(context);
        if (!callback)
            return;
        auto p = callback.player;
        const auto type = int(CallbackType::SubtitleText);
        if (!(p->callbackTypes.load(memory_order_acquire) & (1 << type)))
            return;

        Dart_CObject t{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = type,
            }
        };
        Dart_CObject v0{
            .type = Dart_CObject_kDouble,
            .value = {
                .as_double = start,
            }
        };
        Dart_CObject v1{
            .type = Dart_CObject_kDouble,
            .value = {
                .as_double = end,
            }
        };
        std::vector<Dart_CObject> textObjs;
        std::vector<Dart_CObject*> textObjPtrs;
        textObjs.reserve(texts.size());
        textObjPtrs.reserve(texts.size());
        for (const auto& s : texts) {
            Dart_CObject txt{
                .type = Dart_CObject_kString,
                .value = {
                    .as_string = s.data(),
                }
            };
            textObjs.push_back(txt);
            textObjPtrs.push_back(&textObjs.back());
        }
        Dart_CObject textArray{
            .type = Dart_CObject_kArray,
            .value = {
                .as_array = {
                    .length = (int)textObjPtrs.size(),
                    .values = textObjPtrs.data(),
                },
            }
        };
        Dart_CObject* arr[] = { &t, &v0, &v1, &textArray };
        Dart_CObject msg {
            .type = Dart_CObject_kArray,
            .value = {
                .as_array = {
                    .length = std::size(arr),
                    .values = arr,
                },
            }
        };
        if (!postCObject(send_port, &msg)) {
            clog << __func__ << __LINE__ << "postCObject error" << endl;
            return;
        }
    });

}

FVP_EXPORT void MdkCallbacksUnregisterPort(int64_t handle)
{
    if (!handle) {
        mdk::setLogHandler(nullptr);
        return;
    }

    PlayerEntry entry;
    {
        lock_guard tableLock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend())
            return;
        entry = it->second;
        players.erase(it);
    }
    // entry is destroyed only after every callback lease has left.
    shutdownCallbackEntry(entry);
}

FVP_EXPORT void MdkCallbacksRegisterType(int64_t handle, int type, bool reply)
{
    if (!handle) {
        gCallbackTypes |= (1 << type);
        return;
    }

    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend())
            return;
        entry = it->second;
    }
    if (!entry.player) {
        return;
    }

    {
        lock_guard lock(entry.context->lifecycleMutex);
        if (entry.context->closing)
            return;
        entry.player->reply[type].store(reply, memory_order_release);
        entry.player->callbackTypes.fetch_or(1 << type, memory_order_release);
    }
}

FVP_EXPORT void MdkCallbacksUnregisterType(int64_t handle, int type)
{
    if (!handle) {
        gCallbackTypes &= ~(1 << type);
        return;
    }

    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend())
            return;
        entry = it->second;
    }
    if (!entry.player) {
        return;
    }

    entry.player->callbackTypes.fetch_and(~(1 << type), memory_order_release);
    entry.player->cv[type].notify_all();
}

FVP_EXPORT void MdkCallbacksReplyType(int64_t handle, int type, const void* data)
{
    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend())
            return;
        entry = it->second;
    }
    if (!entry.player) {
        return;
    }

    auto sp = entry.player;
    unique_lock lock(sp->mtx[type]);
    if (data) { // has return value or out parameters
        memcpy(&sp->data[type], data, sizeof(CallbackReply));
    }
    sp->dataReady[type] = true;
    sp->cv[type].notify_one();
}

static bool prepareImpl(int64_t handle, int64_t pos, int64_t seekFlags, void* post_c_object, int64_t send_port, bool hasBoost, bool requestedBoost)
{
    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend())
            return false;
        entry = it->second;
    }
    const auto postCObject = reinterpret_cast<bool(*)(Dart_Port, Dart_CObject*)>(post_c_object);
    auto sp = entry.player;
    weak_ptr<CallbackContext> wp = entry.context;
    const auto tid = this_thread::get_id();
    sp->set(mdk::State::Stopped);
    sp->waitFor(mdk::State::Stopped); // ensure correct state
    sp->prepare(pos, [send_port, postCObject, wp, tid, hasBoost, requestedBoost, pos](int64_t position, bool* boost){
        // Dart's usual reply=false path must still honor the caller's boost
        // choice. Waiting for a Dart reply here risks a native/main deadlock.
        if (hasBoost) fvp::applyPrepareBoost(pos, boost, requestedBoost);
        auto context = wp.lock();
        CallbackLease callback(context);
        if (!callback)
            return false;
        auto p = callback.player;
        const auto type = int(CallbackType::Prepared);
        unique_lock lock(p->mtx[type]);
        p->dataReady[type] = false;
        Dart_CObject t{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = type,
            }
        };
        Dart_CObject v{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = position,
            }
        };
// live video duration is 0 when prepared, and then increases to max read time
        Dart_CObject live{
            .type = Dart_CObject_kBool,
            .value = {
                // Do not call Player::mediaInfo() from MDK's prepare callback.
                // This callback runs inside FrameReader::load while MDK still
                // owns and may replace the MediaInfo stream/metadata storage.
                // Re-entering the public metadata conversion here can iterate
                // a stale unordered_map (MDK_VideoStreamMetadata) and crash.
                // Dart refreshes the live flag from mediaInfo only after the
                // MediaStatus.loaded transition, on its own event turn.
                .as_bool = false,
            }
        };
        Dart_CObject* arr[] = { &t, &v, &live };
        Dart_CObject msg {
            .type = Dart_CObject_kArray,
            .value = {
                .as_array = {
                    .length = std::size(arr),
                    .values = arr,
                },
            },
        };
        if (!postCObject(send_port, &msg)) {
            clog << __func__ << __LINE__ << " postCObject error" << endl; // when?
            return false;
        }
        if (!p->reply[type].load(memory_order_acquire))
            return true;
        if (tid == this_thread::get_id()) {// FIXME: can not convert dart non-static function to native function, and dart object has no address, so func(context, args) is impossible too
            clog << __func__ << "callback in main thread. won't wait callback" << endl;
            return true;
        }
        p->cv[type].wait(lock, [=]{
            return p->dataReady[type] || !(p->callbackTypes.load(memory_order_acquire) & (1 << type));
        });
        fvp::applyPrepareBoost(pos, boost, p->data[type].prepared.boost);
        return p->data[type].prepared.ret;
    }, mdk::SeekFlag(seekFlags));
    return true;
}

// Preserve the original exported ABI and its SDK-default boost behavior.
FVP_EXPORT bool MdkPrepare(int64_t handle, int64_t pos, int64_t seekFlags, void* post_c_object, int64_t send_port)
{
    return prepareImpl(handle, pos, seekFlags, post_c_object, send_port, false, false);
}

FVP_EXPORT bool MdkPrepareWithBoost(int64_t handle, int64_t pos, int64_t seekFlags, bool boost, void* post_c_object, int64_t send_port)
{
    return prepareImpl(handle, pos, seekFlags, post_c_object, send_port, true, boost);
}

FVP_EXPORT bool MdkSeek(int64_t handle, int64_t pos, int64_t seekFlags, void* post_c_object, int64_t send_port)
{
    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend())
            return false;
        entry = it->second;
    }
    const auto postCObject = reinterpret_cast<bool(*)(Dart_Port, Dart_CObject*)>(post_c_object);
    auto sp = entry.player;
    weak_ptr<CallbackContext> wp = entry.context;
    return sp->seek(pos, mdk::SeekFlag(seekFlags), [=](int64_t position){
        auto context = wp.lock();
        CallbackLease callback(context);
        if (!callback)
            return false;
        Dart_CObject t{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = CallbackType::Seek,
            }
        };
        Dart_CObject v{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = position,
            }
        };
        Dart_CObject* arr[] = { &t, &v };
        Dart_CObject msg {
            .type = Dart_CObject_kArray,
            .value = {
                .as_array = {
                    .length = std::size(arr),
                    .values = arr,
                },
            },
        };
        if (!postCObject(send_port, &msg)) {
            clog << __func__ << __LINE__ << " postCObject error" << endl; // when?
            return false;
        }
        return true;
    });
}

extern "C" void* MdkGetPlayerVid(int64_t texId);

FVP_EXPORT bool MdkSnapshot(int64_t handle, int64_t texId, int w, int h, void* post_c_object, int64_t send_port)
{
    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend())
            return false;
        entry = it->second;
    }
    const auto postCObject = reinterpret_cast<bool(*)(Dart_Port, Dart_CObject*)>(post_c_object);
    auto sp = entry.player;
    weak_ptr<CallbackContext> wp = entry.context;
    Player::SnapshotRequest req{
        .width = w,
        .height = h,
    };
    sp->snapshot(&req, [=](const Player::SnapshotRequest* ret, double frameTime)->string {
        auto context = wp.lock();
        CallbackLease callback(context);
        if (!callback)
            return {};
        Dart_CObject t{
            .type = Dart_CObject_kInt64,
            .value = {
                .as_int64 = CallbackType::Snapshot,
            }
        };
        Dart_CObject v{
            .type = Dart_CObject_kTypedData, // copy to dart. External: no copy
            .value = {
                .as_typed_data = {
                    .type = Dart_TypedData_kUint8,
                    .length = ret->stride * ret->height,
                    .values = ret->data,
                },
            }
        };
        Dart_CObject* arr[] = { &t, &v };
        Dart_CObject msg {
            .type = Dart_CObject_kArray,
            .value = {
                .as_array = {
                    .length = std::size(arr),
                    .values = arr,
                },
            },
        };
        if (!postCObject(send_port, &msg)) {
            clog << __func__ << __LINE__ << " postCObject error" << endl; // when?
            return {};
        }
        return {};
    }
#ifdef __ANDROID__
        , MdkGetPlayerVid(texId)
#endif
    );
    return true;
}

FVP_EXPORT int MdkCopyCurrentFrameSince(int64_t handle, int w, int h, int64_t after_sequence, void* post_c_object, int64_t send_port)
{
    if (w <= 0 || h <= 0)
        return false;
    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend())
            return false;
        entry = it->second;
    }
    auto context = entry.context;
    CallbackLease callback(context);
    if (!callback)
        return false;
    auto p = callback.player;
    frameCopyReads.fetch_add(1, memory_order_relaxed);
    const auto snapshot = p->readback.snapshot(after_sequence);
    // No pixel allocation, copy or Dart message for an already published frame.
    if (snapshot.unchanged) {
        frameCopyUnchanged.fetch_add(1, memory_order_relaxed);
        return 2;
    }
    if (!snapshot.frame) return 0;
    const auto& source = snapshot.frame->bytes;
    const auto sourceWidth = snapshot.frame->width;
    const auto sourceHeight = snapshot.frame->height;
    const auto sourceSequence = snapshot.frame->sequence;
    const auto allowUpscaling = snapshot.upscale;
    // The requested dimensions are bounds, not a forced output shape.  Most
    // Telegram "GIFs" are MPEG4 videos and are frequently landscape.  Making
    // every copied frame square both distorts the frame and lets the poster
    // below it show through when Flutter lays the square out with contain.
    const auto requestedScale = min(
        static_cast<double>(w) / static_cast<double>(sourceWidth),
        static_cast<double>(h) / static_cast<double>(sourceHeight));
    // Enlargement adds no source detail. Mobile pool callers retain native
    // pixels and let Flutter's existing fit/filter paint them instead.
    const auto scale = allowUpscaling ? requestedScale : min(1.0, requestedScale);
    const auto outputWidth = max(1, static_cast<int>(lround(sourceWidth * scale)));
    const auto outputHeight = max(1, static_cast<int>(lround(sourceHeight * scale)));
    // The immutable snapshot owns these premultiplied pixels until the post
    // returns. Native-size reads need no second full BGRA allocation/copy.
    // Legacy resized reads use request-local scratch, not a retained thread pool.
    vector<uint8_t> resized;
    const auto* pixels = fvp::frameCopyPixels(source, sourceWidth, sourceHeight,
                                             outputWidth, outputHeight, resized);

    const auto postCObject = reinterpret_cast<bool(*)(Dart_Port, Dart_CObject*)>(post_c_object);
    Dart_CObject type{
        .type = Dart_CObject_kInt64,
        .value = { .as_int64 = CallbackType::Snapshot }
    };
    Dart_CObject data{
        .type = Dart_CObject_kTypedData,
        .value = {
            .as_typed_data = {
                .type = Dart_TypedData_kUint8,
                .length = static_cast<intptr_t>(outputWidth) * outputHeight * 4,
                .values = pixels,
            },
        },
    };
    Dart_CObject sequence{
        .type = Dart_CObject_kInt64,
        .value = { .as_int64 = sourceSequence },
    };
    Dart_CObject actualWidth{
        .type = Dart_CObject_kInt64,
        .value = { .as_int64 = outputWidth },
    };
    Dart_CObject actualHeight{
        .type = Dart_CObject_kInt64,
        .value = { .as_int64 = outputHeight },
    };
    Dart_CObject* values[] = {
        &type, &data, &sequence, &actualWidth, &actualHeight
    };
    Dart_CObject message{
        .type = Dart_CObject_kArray,
        .value = {
            .as_array = {
                .length = static_cast<intptr_t>(size(values)),
                .values = values,
            },
        },
    };
    const auto posted = postCObject(send_port, &message);
    if (posted) frameCopyPosted.fetch_add(1, memory_order_relaxed);
    return posted ? 1 : 0;
}

// Preserve the original ABI and its unconditional readback semantics.
FVP_EXPORT bool MdkCopyCurrentFrame(int64_t handle, int w, int h, void* post_c_object, int64_t send_port)
{
    return MdkCopyCurrentFrameSince(handle, w, h, 0, post_c_object, send_port) == 1;
}

FVP_EXPORT void MdkClearCurrentFrame(int64_t handle)
{
    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend())
            return;
        entry = it->second;
    }
    auto context = entry.context;
    CallbackLease callback(context);
    if (!callback)
        return;
    auto p = callback.player;
    p->readback.clear();
}

// The regular texture renderer does not consume BGRA readback. Keep the
// callback installed for direct legacy callers, but skip conversion/copy for
// players explicitly using only a texture. Clearing also rejects late commits.
FVP_EXPORT void MdkSetFrameCopyBounds(int64_t handle, int width, int height)
{
    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend()) return;
        entry = it->second;
    }
    CallbackLease callback(entry.context);
    if (callback) callback.player->readback.setBounds(width, height);
}

FVP_EXPORT int64_t MdkFrameCopyAllocatedBytes(int64_t handle)
{
    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend()) return 0;
        entry = it->second;
    }
    CallbackLease callback(entry.context);
    return callback ? static_cast<int64_t>(callback.player->readback.allocatedBytes()) : 0;
}

FVP_EXPORT void MdkSetFrameCopyEnabled(int64_t handle, bool enabled)
{
    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend()) return;
        entry = it->second;
    }
    CallbackLease callback(entry.context);
    if (!callback) return;
    auto p = callback.player;
    p->readback.setEnabled(enabled);
}

FVP_EXPORT void MdkGetFrameCopyStats(int64_t* counts)
{
    if (!counts) return;
    counts[0] = frameCopyObserved.load(memory_order_relaxed);
    counts[1] = frameCopySkipped.load(memory_order_relaxed);
    counts[2] = frameCopyConverted.load(memory_order_relaxed);
    counts[3] = frameCopyReads.load(memory_order_relaxed);
}

FVP_EXPORT void MdkGetFrameReadbackStats(int64_t* counts)
{
    counts[0] = frameCopyPosted.load(memory_order_relaxed);
    counts[1] = frameCopyUnchanged.load(memory_order_relaxed);
}

FVP_EXPORT void MdkSetFrameCopyUpscalingEnabled(int64_t handle, bool enabled)
{
    PlayerEntry entry;
    {
        lock_guard lock(playersMutex);
        const auto it = players.find(handle);
        if (it == players.cend()) return;
        entry = it->second;
    }
    CallbackLease callback(entry.context);
    if (!callback) return;
    auto p = callback.player;
    p->readback.setUpscalingEnabled(enabled);
}
