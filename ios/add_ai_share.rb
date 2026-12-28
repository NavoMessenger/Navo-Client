# Restore the standard iOS extension targets after recreating the Xcode project.
require 'xcodeproj'
Dir.chdir(__dir__)
project = Xcodeproj::Project.open('Runner.xcodeproj')
runner = project.targets.find { |target| target.name == 'Runner' }
abort 'Runner target missing' unless runner
# The share extension needs an App Group and the Live Activity needs its
# own WidgetKit target. Existing share-only staging projects can be upgraded.
[
  ['NavoAIShare', 'aiShare', 'AiShare', '15.0'],
  ['NavoActivity', 'aiActivity', 'AiActivity', '16.2']
].each do |name, suffix, folder, deployment|
  next if project.targets.any? { |target| target.name == name }

  target = project.new_target(:app_extension, name, :ios, deployment)
  group = project.main_group.groups.find { |g| g.path == folder } ||
          project.main_group.new_group(folder, folder)
  extras = {}
  if name == 'NavoAIShare'
    target.add_file_references([group.new_file('ShareViewController.swift'),
                                group.new_file('../IncomingShare/IncomingShareInbox.swift')])
    strings = group.new_variant_group('Localizable.strings')
    Dir['AiShare/*.lproj'].sort.each do |path|
      lang = File.basename(path, '.lproj')
      ref = strings.new_file("#{lang}.lproj/Localizable.strings")
      ref.name = lang
    end
    target.resources_build_phase.add_file_reference(strings)
    extras['CODE_SIGN_ENTITLEMENTS'] = 'AiShare/ShareExtension.entitlements'
  else
    source = group.files.find { |file| file.path == 'Generation.swift' } ||
             group.new_file('Generation.swift')
    target.add_file_references([source])
    extras['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = '$(inherited) NAVO_ACTIVITY_WIDGET'
  end
  target.build_configurations.each do |config|
    host = runner.build_configurations.find { |entry| entry.name == config.name }
    # Both extensions inherit version numbers but do not link Flutter plugins.
    config.base_configuration_reference = project.files.find { |f| f.path == 'Flutter/Generated.xcconfig' }
    project_config = project.build_configurations.find { |c| c.name == config.name }
    team = host&.build_settings&.fetch('DEVELOPMENT_TEAM', nil) ||
           project_config&.build_settings&.fetch('DEVELOPMENT_TEAM', nil)
    config.build_settings['DEVELOPMENT_TEAM'] = team if team
    config.build_settings.merge!(extras).merge!(
      'PRODUCT_BUNDLE_IDENTIFIER' => "im.navo.app.#{suffix}",
      'INFOPLIST_FILE' => "#{folder}/Info.plist",
      'APPLICATION_EXTENSION_API_ONLY' => 'YES',
      'TARGETED_DEVICE_FAMILY' => '1,2',
      'CODE_SIGN_STYLE' => 'Automatic',
      'PRODUCT_NAME' => name,
      'OTHER_LDFLAGS' => '',
      'SKIP_INSTALL' => 'YES',
      'SWIFT_VERSION' => '5.0'
    )
  end
  runner.add_dependency(target)
  embed = runner.new_copy_files_build_phase("Embed #{name} Extension")
  embed.symbol_dst_subfolder_spec = :plug_ins
  embed.add_file_reference(target.product_reference)
  runner.build_phases.move(embed, 1)
end
app_group = 'group.im.navo.app.ai'
entitlements = 'Runner/Runner.entitlements'
data = Xcodeproj::Plist.read_from_path(entitlements)
data['com.apple.security.application-groups'] = Array(data['com.apple.security.application-groups']) | [app_group]
Xcodeproj::Plist.write_to_path(data, entitlements)
info = Xcodeproj::Plist.read_from_path('Runner/Info.plist')
info['NavoAIShareGroup'] = app_group
Xcodeproj::Plist.write_to_path(info, 'Runner/Info.plist')
project.save
