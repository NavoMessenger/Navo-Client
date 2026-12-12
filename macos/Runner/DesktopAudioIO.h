#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Duplex VoIP audio for ntgcalls EXTERNAL mode on Apple platforms.
///
/// - macOS: dual HALOutput (full duplex). VoiceProcessingIO is avoided
///   (half-duplex mic gate). Block echo suppressor uses actual speaker output
///   as far-end reference (40–250 ms delay search).
/// - iOS: VoiceProcessingIO (system AEC/AGC).
///
/// Contract with ntgcalls: PCM16 LE, 48 kHz, mono, exact 10 ms frames (960 bytes).
@interface DesktopAudioIO : NSObject

@property(nonatomic, copy, nullable) void (^onCapturePcm)(NSData* pcm, int64_t timestampMs);

/// Requests microphone permission (required before the first capture session).
+ (void)requestMicrophoneAccess:(void (^)(BOOL granted))completion;

/// sampleRate/channels must match ntgcalls AudioDescription (48000 / 1).
- (BOOL)startPlaybackOnlyWithSampleRate:(uint32_t)sampleRate;

- (BOOL)startWithSampleRate:(uint32_t)sampleRate channels:(uint8_t)channels;
- (void)stop;

/// Queue tightly-packed PCM16LE mono samples for playback (any multiple of int16).
- (void)enqueuePlaybackPcm:(const uint8_t*)data length:(int)length;

@property(nonatomic, assign) BOOL muted;

/// Speakerphone routing (earpiece vs loudspeaker). macOS switches HAL output device.
- (void)setSpeakerphoneOn:(BOOL)on;

@end

NS_ASSUME_NONNULL_END
