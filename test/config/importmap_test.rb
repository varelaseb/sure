require "test_helper"

class ImportmapTest < ActiveSupport::TestCase
  # `pin_all_from` only picks up .js files, so every .mjs helper needs its own
  # pin. One left out fails silently: the browser cannot resolve the bare
  # specifier and every controller importing it stops loading.
  test "every .mjs helper under utils is pinned" do
    imports = JSON.parse(Rails.application.importmap.to_json(resolver: ActionController::Base.helpers)).fetch("imports")

    Rails.root.glob("app/javascript/utils/*.mjs").each do |path|
      specifier = "utils/#{path.basename(".mjs")}"
      assert imports.key?(specifier), "#{path.relative_path_from(Rails.root)} is not pinned; add `pin \"#{specifier}\", to: \"#{specifier}.mjs\"` to config/importmap.rb"
    end
  end

  test "preloaded modules stay limited to core boot scripts" do
    preloads = Rails.application.importmap.preloaded_module_paths(resolver: ActionController::Base.helpers)

    assert_operator preloads.size, :<=, 10, "expected <= 10 importmap preloads, got #{preloads.size}: #{preloads.inspect}"
    %w[application turbo stimulus stimulus-loading].each do |core|
      assert preloads.any? { |path| path.include?(core) }, "expected core boot module #{core} to be preloaded"
    end
    %w[d3 pickr floating-ui hotkey donut_chart_controller DS/dialog_controller].each do |lazy|
      assert preloads.none? { |path| path.include?(lazy) }, "expected #{lazy} not to be preloaded on cold boot"
    end
  end

  test "every pinned Stimulus controller round-trips under lazyLoadControllersFrom" do
    imports = JSON.parse(Rails.application.importmap.to_json(resolver: ActionController::Base.helpers)).fetch("imports")
    controllers = imports.keys.select { |key| key.start_with?("controllers/") && key.end_with?("_controller") }

    assert_includes controllers, "controllers/DS/dialog_controller"
    assert_includes controllers, "controllers/nav_press_controller"
    assert_includes controllers, "controllers/screen_skeleton_controller"
    assert_includes controllers, "controllers/viewport_controller"

    controllers.each do |path|
      identifier = path.sub(%r{\Acontrollers/}, "").sub(/_controller\z/, "").gsub("/", "--").gsub("_", "-")
      resolved = "controllers/#{identifier.gsub("--", "/").gsub("-", "_")}_controller"
      assert_equal path, resolved, "Stimulus identifier #{identifier.inspect} does not round-trip to #{path.inspect}"
    end
  end
end
