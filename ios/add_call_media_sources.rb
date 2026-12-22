#!/usr/bin/env ruby
# Adds iOS call-media sources + optional ntgcalls search paths to Runner.
require 'xcodeproj'

proj_path = File.join(__dir__, 'Runner.xcodeproj')
project = Xcodeproj::Project.open(proj_path)
target = project.targets.find { |t| t.name == 'Runner' }
abort 'Runner target not found' unless target

runner_group = project.main_group['Runner'] || project.main_group

files = %w[
  CallMediaPlugin.swift
  CallMediaPlugin.mm
  CallMediaPluginObjC.h
  CallVideoTexture.h
  CallVideoTexture.mm
  CallScreenCapture.h
  CallScreenCapture.mm
  DesktopCameraCapture.h
  DesktopCameraCapture.mm
  DesktopAudioIO.h
  DesktopAudioIO.mm
]

files.each do |name|
  path = File.join('Runner', name)
  existing = runner_group.files.find { |f| f.path == name || f.path == path }
  ref = existing || runner_group.new_file(name)
  next if name.end_with?('.h')
  next if target.source_build_phase.files_references.include?(ref)

  target.add_file_references([ref])
end

(target.build_configurations + project.build_configurations).each do |c|
  headers = c.build_settings['HEADER_SEARCH_PATHS']
  headers = headers ? Array(headers) : ['$(inherited)']
  [
    '$(PROJECT_DIR)/Runner',
    '$(PROJECT_DIR)/Runner/ntgcalls',
    '$(PROJECT_DIR)/Runner/ntgcalls/include',
  ].each do |p|
    headers << p unless headers.include?(p)
  end
  c.build_settings['HEADER_SEARCH_PATHS'] = headers

  lib_paths = c.build_settings['LIBRARY_SEARCH_PATHS']
  lib_paths = lib_paths ? Array(lib_paths) : ['$(inherited)']
  lib_paths << '$(PROJECT_DIR)/Runner/ntgcalls/lib' unless lib_paths.include?('$(PROJECT_DIR)/Runner/ntgcalls/lib')
  c.build_settings['LIBRARY_SEARCH_PATHS'] = lib_paths

  other_ld = c.build_settings['OTHER_LDFLAGS']
  other_ld = other_ld ? Array(other_ld) : ['$(inherited)']
  other_ld << '-lc++' unless other_ld.include?('-lc++')
  # 清理旧方案（此前误用 OTHER_LDFLAGS[sdk=...] 覆盖，$(inherited) 会把
  # 带 force_load 的基础值重新继承回来，模拟器仍会链接真机库）。
  c.build_settings.delete('OTHER_LDFLAGS[sdk=iphonesimulator*]')
  c.build_settings.delete('NTGCALLS_LDFLAGS')
  c.build_settings.delete('NTGCALLS_LDFLAGS[sdk=iphonesimulator*]')
  # Only link ntgcalls when a built library is present (otherwise the app
  # still compiles with NAVO_HAS_NTGCALLS=0 stubs).
  ntg_lib = File.join(__dir__, 'Runner', 'ntgcalls', 'lib')
  has_lib = Dir.glob(File.join(ntg_lib, 'libntgcalls.*')).any?
  if has_lib
    # libntgcalls.a is a merged archive (ntgcalls + wrtc + libwebrtc + FFmpeg +
    # OpenH264). -force_load pulls every member so intra-archive references
    # resolve regardless of member order (plain -l does a single-pass scan and
    # leaves WebRTC cross-references undefined).
    force_load = '$(PROJECT_DIR)/Runner/ntgcalls/lib/libntgcalls.a'
    force_flag = "-force_load #{force_load}"
    other_ld.reject! { |v| v == '-lntgcalls' }
    other_ld.reject! { |v| v.start_with?('-force_load ') }
    other_ld << '$(NTGCALLS_LDFLAGS)' unless other_ld.include?('$(NTGCALLS_LDFLAGS)')
    # 真机链接 ntgcalls；模拟器置空（libntgcalls.a 是 arm64 device 构建，
    # 模拟器链接报 "built for 'iOS'"，CallMediaPlugin 走桩实现）。
    c.build_settings['NTGCALLS_LDFLAGS'] = force_flag
    c.build_settings['NTGCALLS_LDFLAGS[sdk=iphonesimulator*]'] = ''
    # FFmpeg pulls iconv/zlib/bzlib on Apple platforms.
    %w[-liconv -lz -lbz2].each do |lib|
      other_ld << lib unless other_ld.include?(lib)
    end
    # Frameworks required by the WebRTC/ntgcalls/FFmpeg static bundle on iOS.
    %w[
      AVFoundation
      AudioToolbox
      CoreAudio
      CoreMedia
      CoreVideo
      GLKit
      IOSurface
      Metal
      MetalKit
      QuartzCore
      ReplayKit
      VideoToolbox
    ].each do |fw|
      flag = "-framework #{fw}"
      other_ld << flag unless other_ld.include?(flag)
    end
  else
    other_ld.reject! { |v| v == '-lntgcalls' }
    other_ld.reject! { |v| v.start_with?('-force_load ') }
    other_ld.reject! { |v| v == '$(NTGCALLS_LDFLAGS)' }
    %w[-liconv -lz -lbz2].each do |lib|
      other_ld.reject! { |v| v == lib }
    end
    %w[
      AVFoundation
      AudioToolbox
      CoreAudio
      CoreMedia
      CoreVideo
      GLKit
      IOSurface
      Metal
      MetalKit
      QuartzCore
      ReplayKit
      VideoToolbox
    ].each do |fw|
      other_ld.reject! { |v| v == "-framework #{fw}" }
    end
  end
  c.build_settings['OTHER_LDFLAGS'] = other_ld

  c.build_settings['CLANG_CXX_LANGUAGE_STANDARD'] ||= 'gnu++17'
  c.build_settings['CLANG_ENABLE_OBJC_ARC'] = 'YES'
end

# Bridging header already points at GeneratedPluginRegistrant; append our ObjC header.
bridging = File.join(__dir__, 'Runner', 'Runner-Bridging-Header.h')
if File.exist?(bridging)
  contents = File.read(bridging)
  unless contents.include?('CallMediaPluginObjC.h')
    File.write(bridging, contents.rstrip + "\n#import \"CallMediaPluginObjC.h\"\n")
  end
end

project.save
puts 'OK: added iOS call media sources + ntgcalls search paths'
