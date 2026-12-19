# Add the extension to the ephemeral CI project only when both App Store
# profiles authorize its shared, non-sensitive display settings.
def add_notification_service(project, runner, team, app_entitlements, path)
  profile = Xcodeproj::Plist.read_from_path(path)
  entitlements = profile.fetch('Entitlements')
  uuid = profile.fetch('UUID')
  bundle = 'im.navo.app.NotificationService'
  group = 'group.im.navo.app.notifications'
  groups = 'com.apple.security.application-groups'
  unless uuid.match?(/\A[0-9a-f-]{36}\z/i) &&
         profile.fetch('TeamIdentifier').first == team &&
         entitlements['application-identifier'] == "#{team}.#{bundle}" &&
         [app_entitlements, entitlements].all? { |e| Array(e[groups]).include?(group) } &&
         entitlements['get-task-allow'] == false &&
         !profile['IsXcodeManaged'] && !profile['ProvisionedDevices'] &&
         !profile['ProvisionsAllDevices'] && Time.parse(profile.fetch('ExpirationDate').to_s) > Time.now
    abort "Missing compatible App Store profiles for #{bundle} and #{group}"
  end

  target = project.targets.find { |t| t.name == 'NotificationService' }
  unless target
    target = project.new_target(:app_extension, 'NotificationService', :ios, '15.0')
    folder = project.main_group.new_group('NotificationService', 'NotificationService')
    target.add_file_references([folder.new_file('NotificationService.swift')])
    strings = runner.resources_build_phase.files_references.find { |f| f.display_name == 'Localizable.strings' }
    abort 'Missing notification translations' unless strings
    target.resources_build_phase.add_file_reference(strings)
    runner.add_dependency(target)
    embed = runner.new_copy_files_build_phase('Embed Notification Service')
    embed.dst_subfolder_spec = '13'
    embed.add_file_reference(target.product_reference).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
    runner.build_phases.delete(embed)
    thin = runner.build_phases.index { |phase| phase.display_name == 'Thin Binary' }
    runner.build_phases.insert(thin || runner.build_phases.length, embed)
  end
  generated = project.files.find { |f| f.path == 'Flutter/Generated.xcconfig' }
  abort 'Missing Flutter build version settings' unless generated
  target.build_configurations.each do |config|
    config.base_configuration_reference = generated
    config.build_settings.merge!(
      'PRODUCT_BUNDLE_IDENTIFIER' => bundle, 'PRODUCT_NAME' => 'NotificationService',
      # Runner's project-wide linker flags force-load its VoIP libraries.
      'OTHER_LDFLAGS' => '', 'NTGCALLS_LDFLAGS' => '',
      'HEADER_SEARCH_PATHS' => '', 'LIBRARY_SEARCH_PATHS' => '',
      'DEVELOPMENT_TEAM' => team, 'SWIFT_VERSION' => '5.0',
      'INFOPLIST_FILE' => 'NotificationService/Info.plist',
      'CODE_SIGN_ENTITLEMENTS' => 'NotificationService/NotificationService.entitlements',
      'APPLICATION_EXTENSION_API_ONLY' => 'YES', 'SKIP_INSTALL' => 'YES',
      'TARGETED_DEVICE_FAMILY' => '1,2', 'CODE_SIGN_STYLE' => 'Manual',
      'CODE_SIGN_IDENTITY[sdk=iphoneos*]' => 'Apple Distribution',
      'PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*]' => uuid
    )
  end
  app = Xcodeproj::Plist.read_from_path('ios/Runner/Runner.entitlements')
  app[groups] = (Array(app[groups]) + [group]).uniq
  Xcodeproj::Plist.write_to_path(app, 'ios/NotificationService/Runner.entitlements')
  runner.build_configurations.find { |c| c.name == 'Release' }.build_settings['CODE_SIGN_ENTITLEMENTS'] =
    'NotificationService/Runner.entitlements'
  { bundle => uuid }
end
