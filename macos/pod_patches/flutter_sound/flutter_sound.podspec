#
# Local CocoaPods shim for flutter_sound on macOS.
# Upstream 9.x incorrectly ships `taudio.podspec` instead of `flutter_sound.podspec`.
#
Pod::Spec.new do |s|
  s.name             = 'flutter_sound'
  s.version          = '9.30.0'
  s.summary          = 'macOS stub for flutter_sound (Navo desktop build shim)'
  s.description      = <<-DESC
Stub FlutterMacOS plugin so CocoaPods / Flutter plugin registration succeed.
Real Opus voice I/O is not implemented on macOS in this shim.
                       DESC
  s.homepage         = 'https://github.com/Canardoux/flutter_sound'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Navo' => 'dev@local' }

  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'FlutterMacOS'

  s.platform = :osx, '11.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
