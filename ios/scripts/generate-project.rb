# frozen_string_literal: true
# Заново создаёт OneMore.xcodeproj по файлам на диске.
# Нужен только если добавили или удалили файлы: gem install --user-install xcodeproj && ruby scripts/generate-project.rb
# Внимание: выбранная в Xcode команда подписи (Team) и свой Bundle Identifier при этом сбрасываются.
require 'xcodeproj'
require 'fileutils'

root = File.expand_path('..', __dir__)
project_path = File.join(root, 'OneMore.xcodeproj')
FileUtils.rm_rf(project_path)
project = Xcodeproj::Project.new(project_path, false, 60)
project.root_object.development_region = 'en'
project.root_object.known_regions = %w[en ru uk Base]
project.root_object.attributes['LastUpgradeCheck'] = '1500'
project.root_object.attributes['LastSwiftUpdateCheck'] = '1500'

app = project.new_target(:application, 'OneMore', :ios, '16.0', nil, :swift)
unit = project.new_target(:unit_test_bundle, 'OneMoreTests', :ios, '16.0', nil, :swift)
ui = project.new_target(:ui_test_bundle, 'OneMoreUITests', :ios, '16.0', nil, :swift)

# Ссылки на системные библиотеки с путём к конкретному SDK не нужны: Swift подключает их сам.
[app, unit, ui].each do |target|
  target.frameworks_build_phase.files.to_a.each do |file|
    reference = file.file_ref
    file.remove_from_project
    reference&.remove_from_project
  end
end
project.main_group.groups.select { |g| g.display_name == 'Frameworks' }.each do |g|
  g.recursive_children.reverse.each(&:remove_from_project)
  g.remove_from_project
end

def add_tree(project, group, directory, target)
  Dir.children(directory).sort.each do |name|
    path = File.join(directory, name)
    next if name.start_with?('.')

    if File.directory?(path) && !name.end_with?('.xcassets')
      child = group.new_group(name, name)
      add_tree(project, child, path, target)
      next
    end

    reference = group.new_reference(name)
    case File.extname(name)
    when '.swift' then target.source_build_phase.add_file_reference(reference)
    when '.plist', '.entitlements' then next
    else target.resources_build_phase.add_file_reference(reference)
    end
  end
end

[[app, 'OneMore'], [unit, 'OneMoreTests'], [ui, 'OneMoreUITests']].each do |target, name|
  add_tree(project, project.main_group.new_group(name, name), File.join(root, name), target)
end

# Локальный пакет PlayerCore.
package = project.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference)
package.relative_path = 'PlayerCore'
project.root_object.package_references << package
product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
product.product_name = 'PlayerCore'
app.package_product_dependencies << product

# MPVKit: второй движок (MKV, AVI, WebM). Только LGPL-продукт MPVKit; MPVKit-GPL подключать нельзя.
mpv_package = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
mpv_package.repositoryURL = 'https://github.com/mpvkit/MPVKit'
mpv_package.requirement = { 'kind' => 'exactVersion', 'version' => '1.1.1' }
project.root_object.package_references << mpv_package
mpv_product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
mpv_product.package = mpv_package
mpv_product.product_name = 'MPVKit'
app.package_product_dependencies << mpv_product
mpv_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
mpv_file.product_ref = mpv_product
app.frameworks_build_phase.files << mpv_file
link = project.new(Xcodeproj::Project::Object::PBXBuildFile)
link.product_ref = product
app.frameworks_build_phase.files << link

project.build_configurations.each do |config|
  s = config.build_settings
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '16.0'
  s['SWIFT_VERSION'] = '5.0'
  s['LOCALIZATION_PREFERS_STRING_CATALOGS'] = 'YES'
  s['SWIFT_EMIT_LOC_STRINGS'] = 'YES'
  s['ENABLE_USER_SCRIPT_SANDBOXING'] = 'YES'
end

common = {
  'SWIFT_VERSION' => '5.0',
  'IPHONEOS_DEPLOYMENT_TARGET' => '16.0',
  'TARGETED_DEVICE_FAMILY' => '1,2',
  'CODE_SIGN_STYLE' => 'Automatic',
  'CURRENT_PROJECT_VERSION' => '14',
  'MARKETING_VERSION' => '1.6',
  'PRODUCT_NAME' => '$(TARGET_NAME)'
}

app.build_configurations.each do |config|
  s = config.build_settings
  s.merge!(common)
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'app.onemore.player'
  s['INFOPLIST_FILE'] = 'OneMore/Resources/Info.plist'
  s['CODE_SIGN_ENTITLEMENTS'] = 'OneMore/Resources/OneMore.entitlements'
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['ASSETCATALOG_COMPILER_APPICON_NAME'] = 'AppIcon'
  s['ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME'] = 'AccentColor'
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks']
  if config.name == 'Debug'
    s['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = 'DEBUG $(inherited)'
    s['SWIFT_OPTIMIZATION_LEVEL'] = '-Onone'
    s['ENABLE_TESTABILITY'] = 'YES'
  else
    # Образец видео для тестов не попадает в настоящую сборку.
    s['EXCLUDED_SOURCE_FILE_NAMES'] = 'sample.mp4'
  end
end

unit.build_configurations.each do |config|
  s = config.build_settings
  s.merge!(common)
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'app.onemore.player.tests'
  s['GENERATE_INFOPLIST_FILE'] = 'YES'
  s['TEST_HOST'] = '$(BUILT_PRODUCTS_DIR)/OneMore.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/OneMore'
  s['BUNDLE_LOADER'] = '$(TEST_HOST)'
end

ui.build_configurations.each do |config|
  s = config.build_settings
  s.merge!(common)
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'app.onemore.player.uitests'
  s['GENERATE_INFOPLIST_FILE'] = 'YES'
  s['TEST_TARGET_NAME'] = 'OneMore'
end

unit.add_dependency(app)
ui.add_dependency(app)
project.root_object.attributes['TargetAttributes'] = {
  unit.uuid => { 'TestTargetID' => app.uuid },
  ui.uuid => { 'TestTargetID' => app.uuid }
}

project.save

scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.add_test_target(unit)
scheme.add_test_target(ui)
scheme.set_launch_target(app)
scheme.save_as(project_path, 'OneMore', true)
puts "Готово: #{project_path}"
