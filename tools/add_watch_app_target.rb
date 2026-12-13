#!/usr/bin/env ruby
# frozen_string_literal: true

# Adds the Apple Watch app (docs/watch-apps.md § Apple Watch app) to
# ios/Runner.xcodeproj. Idempotent: run it again and it changes nothing. Kept
# so the project change can be reviewed, and redone if the project is ever
# regenerated.
#
#   ruby tools/add_watch_app_target.rb
#
# What it does:
#   * `InvoiceNinjaWatch`, a watchOS 11 app (SwiftUI, one target),
#     com.invoiceninja.admin.watchkitapp, its version from
#     Flutter/Generated.xcconfig; it compiles ios/InvoiceNinjaWatch/**,
#     ios/WatchShared/*, the core in ios/WatchCore/Sources/WatchCore/* and the
#     ninja (ios/HomeWidgets/NinjaView.swift, NinjaCast.swift), with the
#     iPhone app's icon (Runner/AppIcon.icon, which has a watchOS circle);
#   * `WatchWidgets`, its WidgetKit extension (the complications, the Smart
#     Stack card, the watchOS 26 Stop timer control),
#     com.invoiceninja.admin.watchkitapp.WatchWidgets, embedded in the watch
#     app's "Embed App Extensions";
#   * `InvoiceNinjaWatchTests`, a unit test bundle hosted by the watch app:
#     the core's tests (ios/WatchCore/Tests) plus ios/WatchTests;
#   * the watch app embedded in Runner by "Embed Watch Content"
#     ($(CONTENTS_FOLDER_PATH)/Watch), before Flutter's "Thin Binary" (after
#     it, Xcode reports a dependency cycle, as for the extensions);
#   * a shared `InvoiceNinjaWatch` scheme that builds and tests it.
#
# `flutter build ios` finds the companion through
# ios/InvoiceNinjaWatch/Info.plist's WKCompanionAppBundleIdentifier and then
# leaves `-sdk` off, so Xcode builds the watch target with the watchOS SDK.
#
# Uses the `xcodeproj` gem, which ships with CocoaPods.
require 'xcodeproj'

ROOT = File.expand_path('../ios', __dir__)
project = Xcodeproj::Project.open(File.join(ROOT, 'Runner.xcodeproj'))
runner = project.targets.find { |t| t.name == 'Runner' } or abort 'No Runner target'

APP = 'InvoiceNinjaWatch'
WIDGETS = 'WatchWidgets'
TESTS = 'InvoiceNinjaWatchTests'
APP_ID = 'com.invoiceninja.admin.watchkitapp'
TEAM = 'NPC44Y2C98'
WATCHOS = '11.0'

def group(parent, name, path = name)
  parent.children.find { |g| g.display_name == name && g.is_a?(Xcodeproj::Project::Object::PBXGroup) } ||
    parent.new_group(name, path)
end

def file_ref(group, path)
  group.files.find { |f| f.path == path } || group.new_reference(path)
end

def swift_in(dir)
  Dir.children(dir).select { |f| f.end_with?('.swift') }.sort
end

def add_source(target, ref)
  return if target.source_build_phase.files_references.include?(ref)

  target.source_build_phase.add_file_reference(ref)
end

def add_resource(target, ref)
  return if target.resources_build_phase.files_references.include?(ref)

  target.resources_build_phase.add_file_reference(ref)
end

def target(project, name, type)
  project.targets.find { |t| t.name == name } ||
    project.new_target(type, name, :watchos, WATCHOS, project.products_group, :swift)
end

main = project.main_group
app_group = group(main, APP)
views_group = group(app_group, 'Views')
shared_group = group(main, 'WatchShared')
widgets_group = group(main, WIDGETS)
tests_group = group(main, 'WatchTests')
core_group = group(main, 'WatchCore')
home_group = main.children.find { |g| g.display_name == 'HomeWidgets' } or abort 'No HomeWidgets group'
runner_group = main.children.find { |g| g.display_name == 'Runner' } or abort 'No Runner group'

app_sources = swift_in(File.join(ROOT, APP)).map { |f| file_ref(app_group, f) } +
              swift_in(File.join(ROOT, APP, 'Views')).map { |f| file_ref(views_group, f) }
shared_sources = swift_in(File.join(ROOT, 'WatchShared')).map { |f| file_ref(shared_group, f) }
core_sources = swift_in(File.join(ROOT, 'WatchCore/Sources/WatchCore')).map do |f|
  file_ref(core_group, "Sources/WatchCore/#{f}")
end
core_tests = swift_in(File.join(ROOT, 'WatchCore/Tests/WatchCoreTests')).map do |f|
  file_ref(core_group, "Tests/WatchCoreTests/#{f}")
end
ninja = %w[NinjaView.swift NinjaCast.swift].map { |f| file_ref(home_group, f) }
widget_sources = swift_in(File.join(ROOT, WIDGETS)).map { |f| file_ref(widgets_group, f) }
test_sources = swift_in(File.join(ROOT, 'WatchTests')).map { |f| file_ref(tests_group, f) }
%w[Info.plist InvoiceNinjaWatch.entitlements].each { |f| file_ref(app_group, f) }
%w[Info.plist WatchWidgets.entitlements].each { |f| file_ref(widgets_group, f) }
app_xcconfig = file_ref(app_group, "#{APP}.xcconfig")
widgets_xcconfig = file_ref(widgets_group, "#{WIDGETS}.xcconfig")
app_privacy = file_ref(app_group, 'PrivacyInfo.xcprivacy')
widgets_privacy = file_ref(widgets_group, 'PrivacyInfo.xcprivacy')
icon = runner_group.files.find { |f| f.path == 'AppIcon.icon' } or abort 'No Runner/AppIcon.icon'

app = target(project, APP, :application)
widgets = target(project, WIDGETS, :app_extension)
tests = target(project, TESTS, :unit_test_bundle)

common = lambda do |s, config|
  s['SDKROOT'] = 'watchos'
  # The project's own settings say SUPPORTED_PLATFORMS = iphoneos (Flutter's
  # template); inherited, Xcode builds the watch targets for iOS in the
  # Runner's build.
  s['SUPPORTED_PLATFORMS'] = 'watchos watchsimulator'
  s['WATCHOS_DEPLOYMENT_TARGET'] = WATCHOS
  s['TARGETED_DEVICE_FAMILY'] = '4'
  s['DEVELOPMENT_TEAM'] = TEAM
  s['SWIFT_VERSION'] = '5.0'
  s['SWIFT_STRICT_CONCURRENCY'] = 'minimal'
  s['CLANG_ENABLE_OBJC_WEAK'] = 'NO'
  s['CODE_SIGN_STYLE'] = 'Automatic'
  s['CURRENT_PROJECT_VERSION'] = '$(FLUTTER_BUILD_NUMBER)'
  s['MARKETING_VERSION'] = '$(FLUTTER_BUILD_NAME)'
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['ENABLE_PREVIEWS'] = 'NO'
  if config.name == 'Debug'
    s['ENABLE_TESTABILITY'] = 'YES'
    s['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = 'DEBUG'
    s['SWIFT_OPTIMIZATION_LEVEL'] = '-Onone'
  end
  s['VALIDATE_PRODUCT'] = 'YES' unless config.name == 'Debug'
  s.delete('IPHONEOS_DEPLOYMENT_TARGET')
  # No asset catalog of its own: the icon is Runner/AppIcon.icon.
  s.delete('ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME')
  s.delete('ASSETCATALOG_COMPILER_WIDGET_BACKGROUND_COLOR_NAME')
end

app.build_configurations.each do |config|
  config.base_configuration_reference = app_xcconfig
  s = config.build_settings
  common.call(s, config)
  s['ASSETCATALOG_COMPILER_APPICON_NAME'] = 'AppIcon'
  s['CODE_SIGN_ENTITLEMENTS'] = "#{APP}/#{APP}.entitlements"
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['INFOPLIST_FILE'] = "#{APP}/Info.plist"
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks']
  s['PRODUCT_BUNDLE_IDENTIFIER'] = APP_ID
  # Embedded in the iPhone app, never installed on its own.
  s['SKIP_INSTALL'] = 'YES'
end

widgets.build_configurations.each do |config|
  config.base_configuration_reference = widgets_xcconfig
  s = config.build_settings
  common.call(s, config)
  s['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
  s['CODE_SIGN_ENTITLEMENTS'] = "#{WIDGETS}/#{WIDGETS}.entitlements"
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['INFOPLIST_FILE'] = "#{WIDGETS}/Info.plist"
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks',
                                  '@executable_path/../../Frameworks']
  s['PRODUCT_BUNDLE_IDENTIFIER'] = "#{APP_ID}.#{WIDGETS}"
  s['SKIP_INSTALL'] = 'YES'
end

tests.build_configurations.each do |config|
  s = config.build_settings
  common.call(s, config)
  s['BUNDLE_LOADER'] = '$(TEST_HOST)'
  s['TEST_HOST'] = "$(BUILT_PRODUCTS_DIR)/#{APP}.app/#{APP}"
  s['GENERATE_INFOPLIST_FILE'] = 'YES'
  s['PRODUCT_BUNDLE_IDENTIFIER'] = "#{APP_ID}.tests"
  s['CURRENT_PROJECT_VERSION'] = '1'
  s['MARKETING_VERSION'] = '1.0'
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks',
                                  '@loader_path/Frameworks']
end

(app_sources + shared_sources + core_sources + ninja).each { |r| add_source(app, r) }
(widget_sources + shared_sources + core_sources + ninja).each { |r| add_source(widgets, r) }
(test_sources + core_tests).each { |r| add_source(tests, r) }
add_resource(app, app_privacy)
add_resource(app, icon)
add_resource(widgets, widgets_privacy)

# The complications in the watch app.
app_embed = app.copy_files_build_phases.find { |p| p.name == 'Embed App Extensions' } ||
            app.new_copy_files_build_phase('Embed App Extensions')
app_embed.dst_subfolder_spec = '13'
app_embed.dst_path = ''
unless app_embed.files_references.include?(widgets.product_reference)
  bf = app_embed.add_file_reference(widgets.product_reference)
  bf.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end
app.add_dependency(widgets) unless app.dependencies.any? { |d| d.target == widgets }
tests.add_dependency(app) unless tests.dependencies.any? { |d| d.target == app }

# The watch app in the iPhone app, before Thin Binary.
watch_embed = runner.copy_files_build_phases.find { |p| p.name == 'Embed Watch Content' } ||
              runner.new_copy_files_build_phase('Embed Watch Content')
watch_embed.dst_subfolder_spec = '16'
watch_embed.dst_path = '$(CONTENTS_FOLDER_PATH)/Watch'
unless watch_embed.files_references.include?(app.product_reference)
  bf = watch_embed.add_file_reference(app.product_reference)
  bf.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end
thin = runner.build_phases.find { |p| p.respond_to?(:name) && p.name == 'Thin Binary' } or abort 'No Thin Binary phase'
runner.build_phases.delete(watch_embed)
runner.build_phases.insert(runner.build_phases.index(thin), watch_embed)
runner.add_dependency(app) unless runner.dependencies.any? { |d| d.target == app }

# `new_target` links Foundation (and for a test bundle XCTest) through file
# references pinned to the SDK the gem knows, dead on any other Xcode. Swift
# links them anyway: remove them.
[app, widgets, tests].each do |t|
  t.frameworks_build_phase.files.dup.each do |build_file|
    ref = build_file.file_ref
    next unless ref && ref.path.to_s.match?(%r{(Foundation|XCTest|WatchKit)\.framework\z})

    t.frameworks_build_phase.remove_build_file(build_file)
    ref.remove_from_project if ref.build_files.empty?
  end
end
project.frameworks_group.groups.dup.each do |g|
  g.remove_from_project if g.children.empty?
end

project.save

# A shared scheme: `xcodebuild test -scheme InvoiceNinjaWatch` (CI).
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.add_test_target(tests)
scheme.set_launch_target(app)
scheme.save_as(project.path, APP, true)

puts "#{APP}: #{app.source_build_phase.files.size} sources; #{WIDGETS}: #{widgets.source_build_phase.files.size}; " \
     "#{TESTS}: #{tests.source_build_phase.files.size}"
