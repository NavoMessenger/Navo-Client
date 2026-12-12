// Copyright 2023-2025 Wang Bin. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#define USE_TEXCACHE 0

#import "FvpPlugin.h"
#include "mdk/RenderAPI.h"
#include "mdk/Player.h"
#include "../../lib/src/callbacks.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
#endif
#include <mutex>
#include <atomic>
#include <unordered_map>
#include <iostream>
#include <limits>
#include <mach/mach.h>

using namespace mdk;
using namespace std;

namespace {
// Keep a link-time dependency on the playback bridge used by Dart FFI.
[[gnu::used]] const auto kPrepareBridge = &MdkPrepareWithBoost;

constexpr int kMaxTextureEdge = 4096;
constexpr uint64_t kMaxTexturePixels = 16ULL * 1024ULL * 1024ULL;

bool IsValidTextureSize(int width, int height) {
    if (width <= 0 || height <= 0 || width > kMaxTextureEdge || height > kMaxTextureEdge)
        return false;
    const auto pixels = static_cast<uint64_t>(width) * static_cast<uint64_t>(height);
    return pixels <= kMaxTexturePixels;
}

int ProcessThreadCount() {
    thread_act_array_t threads = nullptr;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS)
        return -1;
    if (threads) {
        for (mach_msg_type_number_t index = 0; index < count; ++index)
            mach_port_deallocate(mach_task_self(), threads[index]);
        vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(threads),
                      sizeof(thread_t) * count);
    }
    return static_cast<int>(count);
}
}  // namespace

@interface MetalTexture : NSObject<FlutterTexture>
@end

@implementation MetalTexture {
    @public
    id<MTLDevice> device;
    id<MTLCommandQueue> cmdQueue;
#if TARGET_OS_OSX
    atomic<int> renderIndex;
#else
    id<MTLTexture> texture;
#endif
    CVPixelBufferRef pixbufs[3];
    id<MTLTexture> flutterTextures[3];
    dispatch_semaphore_t blitSlots;
    atomic<int> publishedIndex;
    atomic<uint64_t> publishedSequence;
    uint64_t nextSequence;
    int nextWriteIndex;
    atomic<bool> publishing;
    mutex mtx; // ensure whole frame render pass commands are recorded before blitting
}

- (instancetype)initWithWidth:(int)width height:(int)height
{
    self = [super init];
    if (!self || !IsValidTextureSize(width, height))
        return nil;
    device = MTLCreateSystemDefaultDevice();
    if (!device)
        return nil;
    cmdQueue = [device newCommandQueue];
    if (!cmdQueue)
        return nil;
#if !TARGET_OS_OSX
    auto td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:width height:height mipmapped:NO];
    td.storageMode = MTLStorageModeShared;
    td.usage = MTLTextureUsageRenderTarget;
    texture = [device newTextureWithDescriptor:td];
    if (!texture)
        return nil;
#endif
    auto attr = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(attr, kCVPixelBufferMetalCompatibilityKey, kCFBooleanTrue);
    auto iosurface_props = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(attr, kCVPixelBufferIOSurfacePropertiesKey, iosurface_props); // optional?
    auto outputDescriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:width height:height mipmapped:NO];
    outputDescriptor.storageMode = MTLStorageModeShared;
    outputDescriptor.usage = MTLTextureUsageShaderRead;
#if TARGET_OS_OSX
    outputDescriptor.usage |= MTLTextureUsageRenderTarget;
    renderIndex.store(0);
#endif
    for (int i = 0; i < 3; ++i) {
        const auto pixelStatus = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attr, &pixbufs[i]);
        if (pixelStatus != kCVReturnSuccess || !pixbufs[i]) {
            CFRelease(iosurface_props);
            CFRelease(attr);
            return nil;
        }
        auto iosurface = CVPixelBufferGetIOSurface(pixbufs[i]);
// macos: failed assertion `Texture Descriptor Validation IOSurface textures must use MTLStorageModeManaged or MTLStorageModeShared'
// ios: failed assertion `Texture Descriptor Validation IOSurface textures must use MTLStorageModeShared
        flutterTextures[i] = [device newTextureWithDescriptor:outputDescriptor iosurface:iosurface plane:0];
        if (!flutterTextures[i]) {
            CFRelease(iosurface_props);
            CFRelease(attr);
            return nil;
        }
    }
    CFRelease(iosurface_props);
    CFRelease(attr);
    blitSlots = dispatch_semaphore_create(2);
    publishedIndex.store(-1);
    publishedSequence.store(0);
    nextSequence = 1;
    nextWriteIndex = 0;
    publishing.store(true);
    return self;
}

- (void)dealloc {
    publishing.store(false);
    for (int i = 0; i < 3; ++i) {
        if (pixbufs[i])
            CVPixelBufferRelease(pixbufs[i]);
    }
}

- (CVPixelBufferRef _Nullable)copyPixelBuffer {
    const auto index = publishedIndex.load(memory_order_acquire);
    if (index < 0 || index >= 3 || !pixbufs[index])
        return nil;
    // Flutter may ask for a frame while MDK is buffering. Always return the
    // last Metal-completed pixel buffer; never expose a buffer being written.
    return CVPixelBufferRetain(pixbufs[index]);
}

- (void)stopPublishing {
    publishing.store(false, memory_order_release);
}

#if TARGET_OS_OSX
// Called with mtx held. MDK submits rendering on this command queue; the
// following command completes only after the IOSurface pixels are ready.
- (void)renderFrameWithRegistry:(NSObject<FlutterTextureRegistry>*)registry
                       textureId:(int64_t)textureId
                          render:(double (^)(void))render {
    if (!publishing.load(memory_order_acquire) ||
        dispatch_semaphore_wait(blitSlots, DISPATCH_TIME_NOW) != 0)
        return;
    const auto index = nextWriteIndex;
    renderIndex.store(index, memory_order_release);
    if (render() < 0) {
        dispatch_semaphore_signal(blitSlots);
        return;
    }
    auto completion = [cmdQueue commandBuffer];
    if (!completion) {
        dispatch_semaphore_signal(blitSlots);
        return;
    }
    nextWriteIndex = (nextWriteIndex + 1) % 3;
    [self publishFrameWithBuffer:completion index:index sequence:nextSequence++ registry:registry textureId:textureId];
}
#else
// Called with mtx held immediately after a successful renderVideo().
- (void)enqueueRenderedFrameWithRegistry:(NSObject<FlutterTextureRegistry>*)registry
                               textureId:(int64_t)textureId {
    if (!publishing.load(memory_order_acquire) || !texture || !cmdQueue)
        return;
    if (dispatch_semaphore_wait(blitSlots, DISPATCH_TIME_NOW) != 0)
        return; // preserve the prior completed frame while the GPU catches up
    const auto index = nextWriteIndex;
    nextWriteIndex = (nextWriteIndex + 1) % 3;
    const auto sequence = nextSequence++;
    auto destination = flutterTextures[index];
    auto cmdbuf = [cmdQueue commandBuffer];
    if (!cmdbuf || !destination) {
        dispatch_semaphore_signal(blitSlots);
        return;
    }
    auto blit = [cmdbuf blitCommandEncoder];
    if (!blit) {
        dispatch_semaphore_signal(blitSlots);
        return;
    }
    [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(texture.width, texture.height, texture.depth)
        toTexture:destination destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; // macos 10.15
    [blit endEncoding];
    [self publishFrameWithBuffer:cmdbuf index:index sequence:sequence registry:registry textureId:textureId];
}
#endif

- (void)publishFrameWithBuffer:(id<MTLCommandBuffer>)cmdbuf
                         index:(int)index
                      sequence:(uint64_t)sequence
                      registry:(NSObject<FlutterTextureRegistry>*)registry
                     textureId:(int64_t)textureId {
    dispatch_semaphore_t slots = blitSlots;
    MetalTexture* owner = self;
    [cmdbuf addCompletedHandler:^(id<MTLCommandBuffer> buffer) {
        if (buffer.status == MTLCommandBufferStatusCompleted &&
            owner->publishing.load(memory_order_acquire)) {
            auto previous = owner->publishedSequence.load(memory_order_acquire);
            while (sequence > previous &&
                   !owner->publishedSequence.compare_exchange_weak(previous, sequence,
                       memory_order_acq_rel, memory_order_acquire)) {}
            if (sequence >= owner->publishedSequence.load(memory_order_acquire)) {
                owner->publishedIndex.store(index, memory_order_release);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (owner->publishing.load(memory_order_acquire))
                        [registry textureFrameAvailable:textureId];
                });
            }
        }
        dispatch_semaphore_signal(slots);
    }];
    [cmdbuf commit];
}
@end


class TexturePlayer final: public Player
{
public:
    TexturePlayer(int64_t handle, int width, int height, NSObject<FlutterTextureRegistry>* texReg)
        : Player(reinterpret_cast<mdkPlayerAPI*>(handle))
    {
        mtex_ = [[MetalTexture alloc] initWithWidth:width height:height];
        if (!mtex_)
            return;
        texId_ = [texReg registerTexture:mtex_];
        MetalRenderAPI ra{};
        ra.device = (__bridge void*)mtex_->device;
        ra.cmdQueue = (__bridge void*)mtex_->cmdQueue;
#if TARGET_OS_OSX
        ra.opaque = (__bridge void*)mtex_;
        ra.currentRenderTarget = [](const void* opaque) -> const void* {
            auto target = (__bridge MetalTexture*)opaque;
            const auto index = target->renderIndex.load(memory_order_acquire);
            return (__bridge const void*)target->flutterTextures[index];
        };
#else
        ra.texture = (__bridge void*)mtex_->texture;
#endif
        setRenderAPI(&ra);
        setVideoSurfaceSize(width, height);

        setRenderCallback([this, texReg](void* opaque){
            scoped_lock lock(mtex_->mtx);
#if TARGET_OS_OSX
            [mtex_ renderFrameWithRegistry:texReg textureId:texId_ render:^double{
                return renderVideo();
            }];
#else
            const auto timestamp = renderVideo();
            if (timestamp < 0)
                return;
            [mtex_ enqueueRenderedFrameWithRegistry:texReg textureId:texId_];
#endif
        });
    }

    ~TexturePlayer() override {
        stopRendering();
    }

    void stopRendering() {
        if (!mtex_) return;
        [mtex_ stopPublishing];
        // Detach first so no new callback can queue behind mtx. Locking mtx
        // before setRenderCallback(nullptr) can deadlock when MDK is already
        // dispatching a callback that is waiting for the same mutex.
        setRenderCallback(nullptr);
        scoped_lock lock(mtex_->mtx);
        setVideoSurfaceSize(-1, -1);
    }

    int64_t textureId() const { return texId_;}
    bool valid() const { return mtex_ != nil && texId_ >= 0; }
private:
    int64_t texId_ = -1;
    MetalTexture* mtex_ = nil;
};


@interface FvpPlugin () {
    unordered_map<int64_t, shared_ptr<TexturePlayer>> players;
    // MDK teardown can wait for a decoder/read callback to leave its mutex.
    // Never run that destructor synchronously on Flutter's main thread: a
    // ReleaseRT call otherwise blocks the engine event loop and can deadlock
    // against mdk.read (see macOS hang reports).
    dispatch_queue_t playerReleaseQueue;
    atomic<bool> systemSuspended;
#if TARGET_OS_OSX
    NSArray<id>* systemLifecycleObservers;
#endif
}
@property(readonly, strong, nonatomic) NSObject<FlutterTextureRegistry>* texRegistry;
- (void)releaseAllPlayersForSystemSleep;
@end

@implementation FvpPlugin
+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
#if TARGET_OS_OSX
    auto messenger = registrar.messenger;
#else
    auto messenger = [registrar messenger];
  // Allow audio playback when the Ring/Silent switch is set to silent
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
#endif
    FlutterMethodChannel* channel = [FlutterMethodChannel methodChannelWithName:@"fvp" binaryMessenger:messenger];
    FvpPlugin* instance = [[FvpPlugin alloc] initWithRegistrar:registrar];
#if TARGET_OS_OSX
#else
  [registrar addApplicationDelegate:instance];
#endif
    [registrar publish:instance];
    [registrar addMethodCallDelegate:instance channel:channel];
}

- (instancetype)initWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
    self = [super init];
#if TARGET_OS_OSX
    _texRegistry = registrar.textures;
#else
    _texRegistry = [registrar textures];
#endif
    playerReleaseQueue = dispatch_queue_create(
        "im.navo.fvp.player-release", DISPATCH_QUEUE_SERIAL);
    systemSuspended.store(false);
#if TARGET_OS_OSX
    NSNotificationCenter* center = NSWorkspace.sharedWorkspace.notificationCenter;
    __weak FvpPlugin* weakSelf = self;
    NSMutableArray<id>* observers = [NSMutableArray array];
    for (NSNotificationName name in @[
             NSWorkspaceWillSleepNotification,
             NSWorkspaceScreensDidSleepNotification,
             NSWorkspaceSessionDidResignActiveNotification,
         ]) {
        [observers addObject:[center addObserverForName:name
                                                 object:nil
                                                  queue:NSOperationQueue.mainQueue
                                             usingBlock:^(__unused NSNotification* notification) {
            [weakSelf releaseAllPlayersForSystemSleep];
        }]];
    }
    for (NSNotificationName name in @[
             NSWorkspaceDidWakeNotification,
             NSWorkspaceScreensDidWakeNotification,
             NSWorkspaceSessionDidBecomeActiveNotification,
         ]) {
        [observers addObject:[center addObserverForName:name
                                                 object:nil
                                                  queue:NSOperationQueue.mainQueue
                                             usingBlock:^(__unused NSNotification* notification) {
            FvpPlugin* strongSelf = weakSelf;
            if (strongSelf) strongSelf->systemSuspended.store(false);
        }]];
    }
    systemLifecycleObservers = [observers copy];
#endif
    return self;
}

- (void)releaseAllPlayersForSystemSleep {
    // This is a native safety barrier. The Dart lifecycle listener normally
    // releases these controllers too, but its platform message may not run
    // before macOS suspends the Flutter isolate. Stop frame production here
    // so Power Nap/screen sleep cannot retain or enqueue video textures for
    // hours. Later Dart ReleaseRT calls are intentionally idempotent.
    systemSuspended.store(true);
    if (players.empty()) return;
    __block auto pending = std::move(players);
    players.clear();
    for (auto& pair : pending) {
        if (pair.second) pair.second->stopRendering();
        [_texRegistry unregisterTexture:pair.first];
    }
    auto releaseQueue = playerReleaseQueue;
    dispatch_async(releaseQueue, ^{
        pending.clear();
    });
}

- (void)enqueuePlayerRelease:(shared_ptr<TexturePlayer>)player {
    if (!player) return;
    auto releaseQueue = playerReleaseQueue;
    __block auto releasePlayer = std::move(player);
    dispatch_async(releaseQueue, ^{
        // The last shared_ptr is intentionally destroyed on this serial
        // worker, away from the Flutter platform thread.
        releasePlayer.reset();
    });
}

- (void)enqueueAllPlayersRelease {
    if (players.empty()) return;
    __block auto pending = std::move(players);
    players.clear();
    auto releaseQueue = playerReleaseQueue;
    dispatch_async(releaseQueue, ^{
        pending.clear();
    });
}

- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
    if ([call.method isEqualToString:@"CreateRT"]) {
        if (systemSuspended.load()) {
            result([FlutterError errorWithCode:@"lifecycle_suspended"
                                       message:@"Video texture creation is suspended while the system is asleep"
                                       details:nil]);
            return;
        }
        const auto handle = ((NSNumber*)call.arguments[@"player"]).longLongValue;
        const auto width = ((NSNumber*)call.arguments[@"width"]).intValue;
        const auto height = ((NSNumber*)call.arguments[@"height"]).intValue;
        if (!handle || !IsValidTextureSize(width, height)) {
            result([FlutterError errorWithCode:@"invalid_texture_size"
                                       message:@"Video texture dimensions are invalid or exceed the safety limit"
                                       details:@{ @"width": @(width), @"height": @(height) }]);
            return;
        }
        auto player = make_shared<TexturePlayer>(handle, width, height, _texRegistry);
        if (!player->valid()) {
            result([FlutterError errorWithCode:@"texture_allocation_failed"
                                       message:@"Unable to allocate the bounded video texture"
                                       details:nil]);
            return;
        }
        players[player->textureId()] = player;
        result(@(player->textureId()));
    } else if ([call.method isEqualToString:@"ReleaseRT"]) {
        const auto texId = ((NSNumber*)call.arguments[@"texture"]).longLongValue;
        const auto it = players.find(texId);
        if (it != players.end()) {
            // Move the owner out before erasing the map entry.  Erasing a
            // live shared_ptr here would synchronously run TexturePlayer's
            // MDK destructor on the main thread.
            auto player = std::move(it->second);
            players.erase(it);
            player->stopRendering();
            [_texRegistry unregisterTexture:texId];
            auto releaseQueue = playerReleaseQueue;
            __block auto releasePlayer = std::move(player);
            dispatch_async(releaseQueue, ^{
                // Keep the method result pending until the wrapper is gone;
                // Dart deletes the underlying MDK handle only after this
                // acknowledgement, preventing a use-after-free race.
                releasePlayer.reset();
                // Keep Flutter's method-channel completion on the platform
                // queue. The MDK destructor remains on the worker queue, but
                // replying from it can race Flutter's engine lifecycle on
                // iOS/macOS during route/background teardown.
                dispatch_async(dispatch_get_main_queue(), ^{
                    result(nil);
                });
            });
            return;
        }
        [_texRegistry unregisterTexture:texId];
        result(nil);
    } else if ([call.method isEqualToString:@"MixWithOthers"]) {
        [[maybe_unused]] const auto value = ((NSNumber*)call.arguments[@"value"]).boolValue;
#if TARGET_OS_OSX
#else
        if (value) {
            [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];
        } else {
            [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
        }
#endif
        result(nil);
    } else if ([call.method isEqualToString:@"DrainPlayers"]) {
        __block auto pending = std::move(players);
        players.clear();
        for (auto& pair : pending) {
            if (pair.second) pair.second->stopRendering();
            [_texRegistry unregisterTexture:pair.first];
        }
        auto releaseQueue = playerReleaseQueue;
        dispatch_async(releaseQueue, ^{
            pending.clear();
            dispatch_async(dispatch_get_main_queue(), ^{
                result(nil);
            });
        });
    } else if ([call.method isEqualToString:@"DebugProcessThreadCount"]) {
        const auto count = ProcessThreadCount();
        result(count < 0 ? nil : @(count));
    } else {
        result(FlutterMethodNotImplemented);
    }
}

// ios only, optional. called first in dealloc(texture registry is still alive). plugin instance must be registered via publish
- (void)detachFromEngineForRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  [self enqueueAllPlayersRelease];
}

- (void)dealloc {
#if TARGET_OS_OSX
  NSNotificationCenter* center = NSWorkspace.sharedWorkspace.notificationCenter;
  for (id observer in systemLifecycleObservers) {
    [center removeObserver:observer];
  }
  systemLifecycleObservers = nil;
#endif
}

#if TARGET_OS_OSX
#else
- (void)applicationWillTerminate:(UIApplication *)application {
  [self enqueueAllPlayersRelease];
}
#endif
@end
