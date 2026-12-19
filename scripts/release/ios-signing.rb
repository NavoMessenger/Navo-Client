require 'time'
require 'xcodeproj'

profile_path, export_path = ARGV
profile = Xcodeproj::Plist.read_from_path(profile_path)
entitlements = profile.fetch('Entitlements')
team = profile.fetch('TeamIdentifier').fetch(0)
uuid = profile.fetch('UUID')
bundle_id = 'im.navo.app'

if profile['IsXcodeManaged']
  abort "Xcode-managed provisioning profiles cannot be used with manual signing. Create an App Store Connect profile for #{bundle_id}."
end

unless uuid.match?(/\A[0-9a-f-]{36}\z/i) &&
       entitlements['application-identifier'] == "#{team}.#{bundle_id}" &&
       entitlements['aps-environment'] == 'production' &&
       entitlements['get-task-allow'] == false &&
       !profile['ProvisionedDevices'] && !profile['ProvisionsAllDevices'] &&
       Time.parse(profile.fetch('ExpirationDate').to_s) > Time.now
  abort "An unexpired App Store provisioning profile for #{bundle_id} is required"
end

project = Xcodeproj::Project.open('ios/Runner.xcodeproj')
runner = project.targets.find { |target| target.name == 'Runner' }
release = runner.build_configurations.find { |config| config.name == 'Release' }
unless runner.resolved_build_setting('DEVELOPMENT_TEAM').fetch('Release') == team
  abort 'Provisioning profile team does not match the Runner target'
end

# Scope manual signing to the app target so Pods retain their own settings.
release.build_settings.merge!(
  'CODE_SIGN_STYLE' => 'Manual',
  'CODE_SIGN_IDENTITY[sdk=iphoneos*]' => 'Apple Distribution',
  'PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*]' => uuid
)
profiles = { bundle_id => uuid }
if ARGV[2]
  require_relative 'ios-notification-service'
  profiles.merge!(add_notification_service(project, runner, team, entitlements, ARGV[2]))
end
project.save

export_options = Xcodeproj::Plist.read_from_path('ios/ExportOptions.app-store-connect.plist')
export_options.merge!(
  'signingStyle' => 'manual',
  'signingCertificate' => 'Apple Distribution',
  'provisioningProfiles' => profiles
)
Xcodeproj::Plist.write_to_path(export_options, export_path)
puts uuid
