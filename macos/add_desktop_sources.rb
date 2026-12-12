require 'xcodeproj'
require 'open3'

proj_path = File.join(__dir__, 'Runner.xcodeproj')
project = Xcodeproj::Project.open(proj_path)
target = project.targets.find { |t| t.name == 'Runner' }
abort 'Runner target not found' unless target

runner_group = project.main_group['Runner'] || project.main_group

files = %w[
  NavoChannels.swift
  DesktopStatusTray.swift
  CallMediaPlugin.swift
  CallMediaPlugin.mm
  CallMediaPluginObjC.h
  CallVideoTexture.h
  CallVideoTexture.mm
  DesktopCameraCapture.h
  DesktopCameraCapture.mm
  DesktopComposerCameraPlugin.h
  DesktopComposerCameraPlugin.mm
  DesktopScreenCapture.h
  DesktopScreenCapture.mm
  DesktopAudioIO.h
  DesktopAudioIO.mm
  DesktopWebRtcAec.h
  DesktopWebRtcAec.cpp
  DesktopAec.h
  DesktopAec.cpp
  DesktopVoiceRecorder.swift
]

files.each do |name|
  path = File.join('Runner', name)
  existing = runner_group.files.find { |f| f.path == name || f.path == path }
  ref = existing || runner_group.new_file(name)
  next if target.source_build_phase.files_references.include?(ref)

  if name.end_with?('.h')
    next
  end
  target.add_file_references([ref])
end

webrtc_apm_lib = File.join(__dir__, 'Runner', 'webrtc-apm', 'lib', 'libwebrtc-audio-processing-2.a')
absl_header = File.join(__dir__, 'Runner', 'webrtc-apm', 'include', 'absl', 'base', 'config.h')
# Coarse static archives from scripts/build-webrtc-apm-macos.sh (mirrors Windows).
absl_static_libs = %w[
  absl_base
  absl_flags
  absl_container
  absl_debugging
  absl_strings
  absl_crc
  absl_numeric
  absl_profiling
  absl_hash
  absl_synchronization
  absl_time
  absl_types
]
has_webrtc_apm = File.exist?(webrtc_apm_lib) && File.exist?(absl_header) &&
                 absl_static_libs.all? { |n| File.exist?(File.join(__dir__, 'Runner', 'webrtc-apm', 'lib', "lib#{n}.a")) }

# The downloaded ntgcalls dylib and the locally built APM archives are
# host-architecture artifacts. Xcode archives macOS apps as universal by
# default, which makes the unsupported slice ignore these libraries and then
# fail with undefined ntg_* / AudioProcessingBuilder symbols. Keep Xcode's
# direct Archive action aligned with setup.dart's host-architecture build.
native_arch_files = [File.join(__dir__, 'Runner', 'ntgcalls', 'lib', 'libntgcalls.dylib')]
native_arch_files << webrtc_apm_lib if has_webrtc_apm
native_arch_sets = native_arch_files.map do |path|
  next unless File.exist?(path)

  output, status = Open3.capture2('lipo', '-archs', path)
  status.success? ? output.split : nil
end.compact
supported_native_archs = native_arch_sets.reduce { |common, archs| common & archs } || []
unsupported_native_archs = %w[arm64 x86_64] - supported_native_archs

def brew_or_absl_flag?(flag)
  s = flag.to_s
  return true if s.include?('/opt/homebrew/') || s.include?('/usr/local/Cellar/abseil')
  return true if s.include?('Cellar/abseil')
  return true if s.match?(/\A-labsl_/)
  false
end

(target.build_configurations + project.build_configurations).each do |c|
  headers = c.build_settings['HEADER_SEARCH_PATHS']
  headers = headers ? Array(headers) : ['$(inherited)']
  headers.reject! { |h| brew_or_absl_flag?(h) || h.to_s.include?('abseil') }
  headers << '$(PROJECT_DIR)/Runner' unless headers.include?('$(PROJECT_DIR)/Runner')
  if has_webrtc_apm
    webrtc_inc = '$(PROJECT_DIR)/Runner/webrtc-apm/include/webrtc-audio-processing-2/webrtc'
    absl_inc = '$(PROJECT_DIR)/Runner/webrtc-apm/include'
    headers << webrtc_inc unless headers.include?(webrtc_inc)
    headers << absl_inc unless headers.include?(absl_inc)
  end
  c.build_settings['HEADER_SEARCH_PATHS'] = headers

  lib_paths = c.build_settings['LIBRARY_SEARCH_PATHS']
  lib_paths = lib_paths ? Array(lib_paths) : ['$(inherited)']
  lib_paths.reject! { |p| brew_or_absl_flag?(p) }
  lib_paths << '$(PROJECT_DIR)/Runner/ntgcalls/lib' unless lib_paths.include?('$(PROJECT_DIR)/Runner/ntgcalls/lib')
  if has_webrtc_apm
    apm_lib = '$(PROJECT_DIR)/Runner/webrtc-apm/lib'
    lib_paths << apm_lib unless lib_paths.include?(apm_lib)
  end
  c.build_settings['LIBRARY_SEARCH_PATHS'] = lib_paths

  other_ld = c.build_settings['OTHER_LDFLAGS']
  other_ld = other_ld ? Array(other_ld) : ['$(inherited)']
  other_ld.reject! { |f| brew_or_absl_flag?(f) }
  other_ld << '-lntgcalls' unless other_ld.include?('-lntgcalls')
  other_ld << '-Wl,-rpath,@executable_path/../Frameworks' unless other_ld.any? { |v| v.include?('rpath,@executable_path/../Frameworks') }
  unless other_ld.include?('ScreenCaptureKit')
    other_ld << '-framework'
    other_ld << 'ScreenCaptureKit'
  end
  if has_webrtc_apm
    other_ld << '-lwebrtc-audio-processing-2' unless other_ld.include?('-lwebrtc-audio-processing-2')
    unless other_ld.include?('Foundation')
      other_ld << '-framework'
      other_ld << 'Foundation'
    end
    absl_static_libs.each do |name|
      flag = "-l#{name}"
      other_ld << flag unless other_ld.include?(flag)
    end
  end
  c.build_settings['OTHER_LDFLAGS'] = other_ld

  defs = c.build_settings['GCC_PREPROCESSOR_DEFINITIONS']
  defs = defs ? Array(defs) : ['$(inherited)']
  if has_webrtc_apm
    defs << 'NAVO_HAS_WEBRTC_APM=1' unless defs.any? { |d| d.include?('NAVO_HAS_WEBRTC_APM') }
    defs << 'WEBRTC_LIBRARY_IMPL' unless defs.include?('WEBRTC_LIBRARY_IMPL')
    defs << 'WEBRTC_POSIX' unless defs.include?('WEBRTC_POSIX')
  end
  c.build_settings['GCC_PREPROCESSOR_DEFINITIONS'] = defs

  c.build_settings['CLANG_CXX_LANGUAGE_STANDARD'] ||= 'gnu++17'
  c.build_settings['CLANG_ENABLE_OBJC_ARC'] = 'YES'
  unless supported_native_archs.empty?
    if unsupported_native_archs.empty?
      c.build_settings.delete('EXCLUDED_ARCHS[sdk=macosx*]')
    else
      c.build_settings['EXCLUDED_ARCHS[sdk=macosx*]'] = unsupported_native_archs.join(' ')
    end
  end
end

copy_phase = target.copy_files_build_phases.find { |p| p.name == 'Embed ntgcalls' }
unless copy_phase
  copy_phase = target.new_copy_files_build_phase('Embed ntgcalls')
  copy_phase.symbol_dst_subfolder_spec = :frameworks
end
dylib_path = 'ntgcalls/lib/libntgcalls.dylib'
dylib_ref = runner_group.files.find { |f| f.path&.end_with?('libntgcalls.dylib') }
dylib_ref ||= runner_group.new_file(dylib_path)
unless copy_phase.files_references.include?(dylib_ref)
  bf = copy_phase.add_file_reference(dylib_ref, true)
  bf.settings = { 'ATTRIBUTES' => ['CodeSignOnCopy'] }
end

dsym_phase = target.shell_script_build_phases.find { |p| p.name == 'Package vendored dSYMs' }
unless dsym_phase
  dsym_phase = target.new_shell_script_build_phase('Package vendored dSYMs')
end
dsym_phase.shell_path = '/bin/bash'
dsym_phase.shell_script = '"${SRCROOT}/../scripts/package-macos-vendored-dsyms.sh"'
dsym_phase.always_out_of_date = '1'

project.save
if has_webrtc_apm
  puts 'OK: desktop sources + ntgcalls + WebRTC AEC3 (vendored static abseil)'
else
  puts 'OK: desktop sources + ntgcalls (WebRTC APM incomplete — run scripts/build-webrtc-apm-macos.sh)'
end
