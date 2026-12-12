import FlutterMacOS

enum CallMediaPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    CallMediaPluginObjC.register(with: registrar)
  }

  static func registerViewAttachment(with registrar: FlutterPluginRegistrar) -> () -> Void {
    let attachment = CallMediaPluginObjC.createViewAttachment(with: registrar)
    return {
      CallMediaPluginObjC.disposeViewAttachment(attachment)
    }
  }
}
