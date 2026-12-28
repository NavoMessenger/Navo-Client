# Restore device capability targets after regenerating the Runner project.
require 'xcodeproj'
Dir.chdir(__dir__)
options = ARGV.uniq
abort 'Usage: ruby ios/add_ai_device_capabilities.rb health [weather]' if options.empty? || !(options - %w[health weather]).empty?

project = Xcodeproj::Project.open('Runner.xcodeproj')
runner = project.targets.find { |target| target.name == 'Runner' }
abort 'Runner target missing' unless runner
group = project.main_group.find_subpath('Runner')
entitlements = 'Runner/Runner.entitlements'
info = 'Runner/Info.plist'
rights = Xcodeproj::Plist.read_from_path(entitlements)
plist = Xcodeproj::Plist.read_from_path(info)
options.each do |name|
  source = "AiTools/#{name.capitalize}ToolHandler.swift"
  abort "Missing #{source}" unless File.file?("Runner/#{source}")
  ref = group.files.find { |file| file.path == source } || group.new_file(source)
  runner.add_file_references([ref]) unless runner.source_build_phase.files_references.include?(ref)
  rights["com.apple.developer.#{name}kit"] = true
  if name == 'health'
    plist['NSHealthShareUsageDescription'] = 'Navo reads the health summaries you select when you approve an AI tool request. The results may be sent to your model provider.'
  end
  runner.build_configurations.each do |config|
    settings = config.build_settings
    key = 'SWIFT_ACTIVE_COMPILATION_CONDITIONS'
    flags = Array(settings[key] || '$(inherited)').join(' ').split
    settings[key] = (flags | ["NAVO_#{name.upcase}"]).join(' ')
    next unless name == 'weather'
    linker = Array(settings['OTHER_LDFLAGS'] || '$(inherited)')
    settings['OTHER_LDFLAGS'] = linker + %w[-weak_framework WeatherKit] unless linker.join(' ').include?('WeatherKit')
  end
end
Xcodeproj::Plist.write_to_path(rights, entitlements)
Xcodeproj::Plist.write_to_path(plist, info)
project.save
