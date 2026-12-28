# Both extensions are embedded by the Runner build. Retain --embed as a
# compatibility entry point for device scripts. Do not replace Xcode's signed
# App Group extension with an independently signed keychain-only product.
require 'open3'
require 'json'
require 'tmpdir'
require 'fileutils'

abort 'Usage: ruby ios/build_ai_extensions.rb [--embed]' unless (ARGV - ['--embed']).empty?
app = File.expand_path('../build/ios/iphoneos/Runner.app', __dir__)
abort 'Build the iPhone application first' unless File.directory?(app)

def run(*args)
  output, error, status = Open3.capture3(*args)
  abort "#{args.first} failed: #{error.lines.first}" unless status.success?
  output
end

def plist(data)
  output, _, status = Open3.capture3('plutil', '-convert', 'json', '-o', '-', '-', stdin_data: data)
  abort 'Invalid bundle or entitlement plist' unless status.success?
  JSON.parse(output)
end

def rights(bundle)
  plist(run('codesign', '-d', '--entitlements', ':-', bundle))
end

run('codesign', '--verify', '--deep', '--strict', app)
host = plist(File.binread("#{app}/Info.plist"))
signed = rights(app)
id = host.fetch('CFBundleIdentifier')
group = host.fetch('NavoAIShareGroup')
abort 'Unexpected host' unless id == 'im.navo.app' && group == "group.#{id}.ai"
abort 'Missing app group' unless signed.fetch('com.apple.security.application-groups').include?(group)
abort 'Missing HealthKit usage text' if host['NSHealthShareUsageDescription'].to_s.empty?
abort 'Health writes are not required' if host.key?('NSHealthUpdateUsageDescription')
%w[healthkit weatherkit].each do |name|
  abort "Missing #{name}" unless signed["com.apple.developer.#{name}"] == true
end
abort 'Unexpected test bundle' unless Dir.glob("#{app}/PlugIns/*.xctest").empty?
%w[en zh-Hans zh-Hant].each do |language|
  localized = plist(File.binread("#{app}/#{language}.lproj/InfoPlist.strings"))
  abort "Missing #{language} Health consent text" if localized['NSHealthShareUsageDescription'].to_s.strip.empty?
end
abort 'Live activities disabled' unless host['NSSupportsLiveActivities']
%w[alpine-rootfs.zip libvdso.so.elf VERSION RootfsPatch.bundle].each do |name|
  abort "Missing workspace resource #{name}" unless File.exist?("#{app}/#{name}")
end
assets = "#{app}/Frameworks/App.framework/flutter_assets/packages/Kelivo/assets/skills"
%w[skill-creator visualize].each do |skill|
  abort "Missing built-in skill #{skill}" unless File.size?("#{assets}/#{skill}/SKILL.md")
end
Dir.mktmpdir('navo-extension-check-') do |temp|
  run('codesign', '-d', "--extract-certificates=#{temp}/host", app)
  {'NavoAIShare' => 'aiShare', 'NavoActivity' => 'aiActivity'}.each do |name, suffix|
    path = "#{app}/PlugIns/#{name}.appex"
    run('codesign', '--verify', '--strict', path)
    run('codesign', '-d', "--extract-certificates=#{temp}/#{name}", path)
    abort 'Signing identity differs' unless FileUtils.compare_file("#{temp}/host0", "#{temp}/#{name}0")
    info = plist(File.binread("#{path}/Info.plist"))
    abort "Wrong #{name} identifier" unless info['CFBundleIdentifier'] == "#{id}.#{suffix}"
    %w[CFBundleName CFBundleExecutable CFBundlePackageType].each do |key|
      abort "#{name} has no #{key}" if info[key].to_s.strip.empty?
    end
    %w[CFBundleShortVersionString CFBundleVersion].each do |key|
      abort "#{name} version differs" unless info[key] == host[key]
    end
    if name == 'NavoAIShare'
      ext_rights = rights(path)
      abort 'Inconsistent inbox' unless info['NavoAIShareGroup'] == group &&
        ext_rights['com.apple.security.application-groups'] == [group]
      abort 'Unexpected keychain access' unless (Array(ext_rights['keychain-access-groups']) &
        Array(signed['keychain-access-groups'])).empty?
    end
    puts "#{name} embedded and verified"
  end
end
