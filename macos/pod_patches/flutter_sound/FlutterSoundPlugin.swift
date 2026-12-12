import FlutterMacOS
import Foundation

/// Completes flutter_sound's method-channel handshake on macOS.
///
/// Upstream 9.x does not ship a real desktop backend. Playback/recording of
/// Telegram Opus voice notes on macOS is handled in Dart via video_player+fvp
/// (`lib/chat/voice_audio.dart`). This plugin only acknowledges open/close so
/// accidental flutter_sound calls do not hang.
public class FlutterSoundPlugin: NSObject, FlutterPlugin {
  private var playerSlots = Set<Int>()
  private var recorderSlots = Set<Int>()

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = FlutterSoundPlugin()
    for name in [
      "xyz.canardoux.flutter_sound_player",
      "xyz.canardoux.flutter_sound_recorder",
    ] {
      let channel = FlutterMethodChannel(name: name, binaryMessenger: registrar.messenger)
      channel.setMethodCallHandler { call, result in
        instance.handle(call: call, channelName: name, result: result)
      }
    }
  }

  private func handle(call: FlutterMethodCall, channelName: String, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let slot = args["slotNo"] as? Int ?? 0
    let isPlayer = channelName.contains("player")

    switch call.method {
    case "resetPlugin":
      if isPlayer { playerSlots.removeAll() } else { recorderSlots.removeAll() }
      result(nil)
    case "openPlayer", "openRecorder":
      if isPlayer { playerSlots.insert(slot) } else { recorderSlots.insert(slot) }
      // flutter_sound expects an int state back from open*.
      result(0)
    case "closePlayer", "closeRecorder", "stopPlayer", "stopRecorder",
         "pausePlayer", "resumePlayer", "setSubscriptionDuration", "setLogLevel":
      result(0)
    case "isDecoderSupported", "isEncoderSupported":
      result(false)
    case "getPlayerState", "getRecorderState":
      result(0)
    case "getResourcePath":
      result(NSNull())
    case "startPlayer", "startRecorder", "seekToPlayer", "setVolume", "setSpeed":
      result(
        FlutterError(
          code: "unsupported_platform",
          message: "flutter_sound native I/O is not available on macOS; use the Dart desktop backend",
          details: call.method
        )
      )
    default:
      result(0)
    }
  }
}
