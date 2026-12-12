import AVFoundation
import FlutterMacOS
import Foundation

/// Records AAC voice notes on macOS (flutter_sound has no real desktop backend).
final class DesktopVoiceRecorder {
  private var recorder: AVAudioRecorder?
  private var outputURL: URL?

  func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isSupported":
      result(true)
    case "prepare":
      prepare(result: result)
    case "permissionStatus":
      switch AVCaptureDevice.authorizationStatus(for: .audio) {
      case .authorized: result("granted")
      case .notDetermined: result("notDetermined")
      case .denied, .restricted: result("denied")
      @unknown default: result("unknown")
      }
    case "start":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String, !path.isEmpty
      else {
        result(
          FlutterError(
            code: "invalid_arguments",
            message: "path is required",
            details: nil
          )
        )
        return
      }
      start(path: path, result: result)
    case "peakLevel":
      guard let recorder, recorder.isRecording else {
        result(nil)
        return
      }
      recorder.updateMeters()
      result(pow(10.0, Double(recorder.peakPower(forChannel: 0)) / 20.0))
    case "stop":
      stop(result: result)
    case "cancel":
      cancel(result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func prepare(result: @escaping FlutterResult) {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      result(true)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .audio) { granted in
        DispatchQueue.main.async { result(granted) }
      }
    case .denied, .restricted:
      result(false)
    @unknown default:
      result(false)
    }
  }

  private func start(path: String, result: @escaping FlutterResult) {
    stopRecorderKeepingFile()
    let url = URL(fileURLWithPath: path)
    outputURL = url
    let settings: [String: Any] = [
      AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
      AVSampleRateKey: 48_000,
      AVNumberOfChannelsKey: 1,
      AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
      AVEncoderBitRateKey: 64_000,
    ]
    do {
      let recorder = try AVAudioRecorder(url: url, settings: settings)
      recorder.isMeteringEnabled = true
      guard recorder.prepareToRecord(), recorder.record() else {
        result(
          FlutterError(
            code: "record_failed",
            message: "AVAudioRecorder failed to start",
            details: nil
          )
        )
        return
      }
      self.recorder = recorder
      result(nil)
    } catch {
      result(
        FlutterError(
          code: "record_failed",
          message: error.localizedDescription,
          details: nil
        )
      )
    }
  }

  private func stop(result: @escaping FlutterResult) {
    let url = outputURL
    stopRecorderKeepingFile()
    result(url?.path)
  }

  private func cancel(result: @escaping FlutterResult) {
    let url = outputURL
    stopRecorderKeepingFile()
    if let url {
      try? FileManager.default.removeItem(at: url)
    }
    outputURL = nil
    result(nil)
  }

  private func stopRecorderKeepingFile() {
    if let recorder, recorder.isRecording {
      recorder.stop()
    }
    recorder = nil
  }
}
