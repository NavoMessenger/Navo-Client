/*
 * Copyright (c) 2023-2026 WangBin <wbsecg1 at gmail.com>
 */
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
#include <jni.h>
#include <android/native_window_jni.h>
#include <android/log.h>
//#include <vulkan/vulkan.h> // before any mdk header
#include <mdk/Player.h>
#include <mdk/MediaInfo.h>
#include <cassert>
#include <unordered_map>
#include <iostream>
#include <mutex>
#include <thread>
#include <sys/system_properties.h>

using namespace std;

class TexturePlayer final : public mdk::Player
{
public:
    TexturePlayer(jlong handle)
        : mdk::Player(reinterpret_cast<mdkPlayerAPI*>(handle))
    {
    }

    int width = 0;
    int height = 0;
    jobject surface = nullptr;
    void* vo_opaque = nullptr; // can change by TextureRegistry.SurfaceProducer.Callback
    bool directSurface = false; // decoder renders into the surface, no GL renderer
    std::mutex stateMutex;

    jobject detachSurface() {
        std::lock_guard lock(stateMutex);
        if (directSurface) setDecoders(mdk::MediaType::Video, {});
        updateNativeSurface(nullptr);
        auto old = surface;
        surface = nullptr;
        vo_opaque = nullptr;
        directSurface = false;
        return old;
    }

    void resizeSurface(jint w, jint h) {
        std::lock_guard lock(stateMutex);
        width = w;
        height = h;
        if (!directSurface && surface) updateNativeSurface(surface, w, h);
    }

    void setSurface(JNIEnv* env, jobject value, jint w, jint h,
                    jboolean tunnel) {
        std::lock_guard lock(stateMutex);
        surface = env->NewGlobalRef(value);
        width = w;
        height = h;
        directSurface = tunnel;
        if (tunnel) {
            setDecoders(mdk::MediaType::Video,
                {"AMediaCodec:dv=1:image=0:surface=" +
                 std::to_string((intptr_t)surface)});
        } else {
            updateNativeSurface(surface, w, h);
            vo_opaque = surface;
        }
    }

    void* videoOpaque() {
        std::lock_guard lock(stateMutex);
        return vo_opaque;
    }
private:
};

static unordered_map<int64_t, shared_ptr<TexturePlayer>> players;
static std::mutex playersMutex;

static void releasePlayerAsync(shared_ptr<TexturePlayer> player) {
    if (!player) return;
    // MDK teardown can wait for decoder callbacks. Do not destroy the wrapper
    // on Android's UI/SurfaceProducer callback thread.
    std::thread([player = std::move(player)]() mutable {
        player.reset();
    }).detach();
}

static shared_ptr<TexturePlayer> takePlayer(int64_t texId) {
    std::lock_guard lock(playersMutex);
    const auto it = players.find(texId);
    if (it == players.end()) return nullptr;
    auto player = std::move(it->second);
    players.erase(it);
    return player;
}

static void detachPlayer(JNIEnv* env, shared_ptr<TexturePlayer> player) {
    if (!player) return;
    auto surface = player->detachSurface();
    if (surface) env->DeleteGlobalRef(surface);
    releasePlayerAsync(std::move(player));
}


extern "C" {

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
    clog << "JNI_OnLoad" << endl;
    mdk::javaVM(vm);
    // Navo: MDK's GPU profiler has crashed during library initialization on
    // Android 14/15 devices and is not required for playback.

    JNIEnv *env = nullptr;
    if (vm->GetEnv((void **) &env, JNI_VERSION_1_4) != JNI_OK || !env) {
        clog << "GetEnv for JNI_VERSION_1_4 failed" << endl;
        return -1;
    }

    return JNI_VERSION_1_4;
}

void JNI_OnUnload(JavaVM *vm, void *reserved) {
    clog << "JNI_OnUnload" << endl;
}
}

extern "C"
JNIEXPORT void JNICALL
Java_com_mediadevkit_fvp_FvpPlugin_nativeSetSurface(JNIEnv *env, jobject thiz, jlong player_handle,
    jlong tex_id, jobject surface, jint w, jint h, jboolean tunnel) {
    if (!player_handle || !surface) {
        if (auto player = takePlayer(tex_id)) {
            detachPlayer(env, std::move(player));
        } else {
            clog << "player not found(already removed?) for textureId " + std::to_string(tex_id) + " surface " + std::to_string((intptr_t)surface) << endl;
        }
        return;
    }
    // SurfaceProducer may replace its Surface without delivering cleanup
    // first. Release the previous global reference before replacing the map
    // entry so reconnects cannot leak one reference per resize/recreation.
    if (auto existing = takePlayer(tex_id)) {
        detachPlayer(env, std::move(existing));
    }
    assert(surface && "null surface");
    auto player = make_shared<TexturePlayer>(player_handle);
    clog << __func__ << endl;
    // MediaCodec writes into a tunneled Surface directly; the surface only
    // exists after prepare(), so setSurface applies the required decoder
    // reopen. Non-tunneled playback uses MDK's native surface path.
    player->setSurface(env, surface, w, h, tunnel);
    {
        std::lock_guard lock(playersMutex);
        players[tex_id] = std::move(player);
    }
}

// Final disposal path used by Dart after a controller has released its
// texture. Unlike SurfaceProducer cleanup, this path must complete the MDK
// wrapper destruction before the Dart isolate deletes the underlying player
// handle; it is invoked from a dedicated Java release worker, not the UI
// thread.
extern "C"
JNIEXPORT void JNICALL
Java_com_mediadevkit_fvp_FvpPlugin_nativeReleaseSurface(
    JNIEnv *env, jobject thiz, jlong tex_id) {
    auto player = takePlayer(tex_id);
    if (!player) return;
    auto surface = player->detachSurface();
    if (surface) env->DeleteGlobalRef(surface);
    player.reset();
}

extern "C"
JNIEXPORT void JNICALL
Java_com_mediadevkit_fvp_FvpPlugin_nativeSetSurfaceSize(JNIEnv *env, jobject thiz, jlong tex_id,
                                                        jint w, jint h) {
    shared_ptr<TexturePlayer> player;
    {
        std::lock_guard lock(playersMutex);
        const auto it = players.find(tex_id);
        if (it != players.end()) player = it->second;
    }
    if (!player) {
        return;
    }
    player->resizeSurface(w, h);
}

extern "C"
JNIEXPORT bool JNICALL
MdkIsEmulator()
{
    // run getprop to see all properties
    char v[PROP_VALUE_MAX+1];
    __system_property_get("ro.kernel.qemu", v);
    if (atoi(v) == 1)
        return true;
    __system_property_get("ro.boot.qemu", v);
    if (atoi(v) == 1)
        return true;
    __system_property_get("ro.product.board", v);
    if (strstr(v, "goldfish"))
        return true;
    __system_property_get("ro.hardware.egl", v);
    if (strstr(v, "emulation"))
        return true;
    __system_property_get("ro.hardware", v);
    if (strstr(v, "ranchu"))
        return true;
    __system_property_get("ro.build.characteristics", v);
    if (strstr(v, "emulator"))
        return true;
    return false;
}

extern "C"
JNIEXPORT void* JNICALL
MdkGetPlayerVid(int64_t tex_id)
{
    if (tex_id < 0)
        return nullptr;
    shared_ptr<TexturePlayer> player;
    {
        std::lock_guard lock(playersMutex);
        const auto it = players.find(tex_id);
        if (it != players.end()) player = it->second;
    }
    if (player) return player->videoOpaque();
    return nullptr;
}
