import Flutter

enum CallMediaPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    CallMediaPluginObjC.register(with: registrar)
  }
}
