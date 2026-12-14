# WKWebView can deliver KVO after its Flutter engine has detached. The
# generated pigeonApiNSObject getter dereferences an unowned registrar, so
# check the weak reference BEFORE evaluating that getter. Compile a private
# copy for this Pods project without changing the shared Flutter pub cache.
def navo_guard_webkit_observer(installer)
  target = installer.pods_project.targets.find { |t| t.name == 'webview_flutter_wkwebview' }
  raise 'Missing WebKit plugin target' unless target

  name = 'WebViewProxyAPIDelegate.swift'
  ref = target.source_build_phase.files_references.find { |r| r && File.basename(r.path) == name }
  raise "Missing #{name}, review WebKit teardown guard" unless ref

  source = File.read(ref.real_path)
  field = 'unowned let registrar: ProxyAPIRegistrar'
  callback = '    NSObjectImpl.handleObserveValue('
  unless source.scan(field).size == 1 && source.scan(callback).size == 1
    raise "Unexpected #{name}, review WebKit teardown guard"
  end
  source.sub!(field, 'weak var registrar: ProxyAPIRegistrar?')
  source.sub!(callback, "    guard let registrar = registrar, !registrar.ignoreCallsToDart else { return }\n" + callback)
  output = installer.sandbox.root + 'NavoWebKit' + name
  output.dirname.mkpath
  output.write(source) unless output.exist? && output.read == source
  ref.source_tree = 'SOURCE_ROOT'
  ref.path = output.relative_path_from(installer.sandbox.root).to_s
end
