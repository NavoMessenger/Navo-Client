require 'xcodeproj'

proj_path = File.join(__dir__, 'Runner.xcodeproj')
project = Xcodeproj::Project.open(proj_path)
target = project.targets.find { |t| t.name == 'Runner' }
abort 'Runner target not found' unless target

group = project.main_group['Frameworks'] || project.main_group.new_group('Frameworks')
existing = group.files.find { |f| f.path && f.path.end_with?('tdjson.framework') }
ref = existing || group.new_file('tdjson/tdjson.framework')

target.frameworks_build_phase.add_file_reference(ref, true)

embed = target.copy_files_build_phases.find { |p| p.symbol_dst_subfolder_spec == :frameworks }
unless embed
  embed = target.new_copy_files_build_phase('Embed Frameworks')
  embed.symbol_dst_subfolder_spec = :frameworks
end
bf = embed.add_file_reference(ref, true)
bf.settings = { 'ATTRIBUTES' => ['CodeSignOnCopy', 'RemoveHeadersOnCopy'] }

(target.build_configurations + project.build_configurations).each do |c|
  paths = c.build_settings['FRAMEWORK_SEARCH_PATHS']
  paths = paths ? Array(paths) : ['$(inherited)']
  paths << '$(PROJECT_DIR)/tdjson' unless paths.include?('$(PROJECT_DIR)/tdjson')
  c.build_settings['FRAMEWORK_SEARCH_PATHS'] = paths
  rpaths = c.build_settings['LD_RUNPATH_SEARCH_PATHS']
  rpaths = rpaths ? Array(rpaths) : ['$(inherited)']
  %w[
    @executable_path/../Frameworks
    @loader_path/Frameworks
  ].each do |rpath|
    rpaths << rpath unless rpaths.include?(rpath)
  end
  c.build_settings['LD_RUNPATH_SEARCH_PATHS'] = rpaths
end

project.save
puts 'OK: linked + embedded tdjson.framework into macOS Runner'
puts "Link phase files: #{target.frameworks_build_phase.files.map { |f| f.display_name }.join(', ')}"
puts "Embed phase files: #{embed.files.map { |f| f.display_name }.join(', ')}"
