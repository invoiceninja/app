#!/usr/bin/env ruby
# frozen_string_literal: true

# Adds the Apple Watch app's own translations (docs/watch-apps.md § Apple
# Watch app, Words) to ios/Runner.xcodeproj: every
# ios/InvoiceNinjaWatch/<lang>.lproj/Watch.strings, as one `Watch.strings`
# variant group, in the resources of both the watch app (its screens,
# notifications and the complications' labels) and WatchWidgets (the Stop
# timer Control's reply, which runs in the extension). `WatchWords.own` reads
# the `Watch` table of the bundle it runs in.
#
# Idempotent: run it again and it changes nothing; run it after adding a
# language's folder and it adds only that one.
#
#   ruby tools/add_watch_localizations.rb
#
# Uses the `xcodeproj` gem, which ships with CocoaPods.
require 'xcodeproj'

ROOT = File.expand_path('../ios', __dir__)
project = Xcodeproj::Project.open(File.join(ROOT, 'Runner.xcodeproj'))
targets = %w[InvoiceNinjaWatch WatchWidgets].map do |name|
  project.targets.find { |t| t.name == name } or abort "No #{name} target (run tools/add_watch_app_target.rb)"
end

app_group = project.main_group.children.find { |g| g.display_name == 'InvoiceNinjaWatch' } or
  abort 'No InvoiceNinjaWatch group'
words = app_group.children.find { |g| g.display_name == 'Watch.strings' } ||
        app_group.new_variant_group('Watch.strings')

regions = Dir.glob(File.join(ROOT, 'InvoiceNinjaWatch', '*.lproj', 'Watch.strings')).sort.map do |path|
  File.basename(File.dirname(path), '.lproj')
end
abort 'No ios/InvoiceNinjaWatch/*.lproj/Watch.strings' if regions.empty?

regions.each do |region|
  rel = "#{region}.lproj/Watch.strings"
  next if words.files.any? { |f| f.path == rel }

  ref = words.new_reference(rel)
  ref.name = region
  ref.last_known_file_type = 'text.plist.strings'
end
# A language whose folder is gone.
words.files.dup.each do |f|
  f.remove_from_project unless regions.include?(File.basename(File.dirname(f.path), '.lproj'))
end

targets.each do |target|
  next if target.resources_build_phase.files_references.include?(words)

  target.resources_build_phase.add_file_reference(words)
end

# Xcode keeps a translation only for a region the project knows; these are the
# app's own (tools/add_home_widgets_target.rb's APPLE_REGIONS) already.
project.root_object.known_regions = (project.root_object.known_regions | regions)

project.save
puts "Watch.strings: #{regions.size} languages (#{regions.join(' ')}) in #{targets.map(&:name).join(', ')}"
