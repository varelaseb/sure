# frozen_string_literal: true

require "test_helper"

# DS::DonutRing is the one part that draws segmented donut ring SVGs across
# Sure (docs/llm-guides/design-system.md#donut-rings). Views, components,
# helpers, and scripts must not hand-roll SVG donut rings outside
# DS::DonutRing, every donut-chart caller must render DS::DonutRing server-side,
# and donut_chart_controller.js must not import D3 or rebuild SVG arc paths.
class DonutRingTest < ActiveSupport::TestCase
  GLOBS = %w[
    app/views/**/*.erb
    app/components/**/*.{rb,erb}
    app/helpers/**/*.rb
    app/javascript/**/*.js
  ].freeze
  PARTS = %w[
    app/components/DS/donut_ring.rb
    app/components/DS/donut_ring.html.erb
  ].freeze
  CONTROLLER_PATH = "app/javascript/controllers/donut_chart_controller.js"

  HAND_ROLLED = [
    /<svg\b[^>]*data-ssr=["']true["']/,
    /<path\b[^>]*class=["'][^"']*\bvisible-path\b/,
    /<g\b[^>]*class=["'][^"']*\barc\b/,
    /\bfunction\s+buildArcPath\b/,
    /\bfunction\s+cornerTangents\b/
  ].freeze

  D3_IMPORT = %r{\bfrom\s+["']d3(?:[-/][^"']*)?["']|\bimport\s+["']d3(?:[-/][^"']*)?["']}

  test "only DS::DonutRing draws segmented donut ring SVGs" do
    assert_empty hand_rolled_rings, <<~MESSAGE
      Render DS::DonutRing for segmented donut rings (docs/llm-guides/design-system.md#donut-rings):
      #{hand_rolled_rings.join("\n")}
    MESSAGE
  end

  test "every donut-chart caller renders DS::DonutRing" do
    callers_missing_ring = Dir.glob([
      Rails.root.join("app/views/**/*.erb").to_s,
      Rails.root.join("app/components/**/*.erb").to_s
    ]).sort.filter_map do |path|
      content = File.read(path)
      next unless content.include?("donut-chart")
      next if content.include?("DS::DonutRing")

      Pathname.new(path).relative_path_from(Rails.root).to_s
    end

    assert_empty callers_missing_ring, <<~MESSAGE
      Every donut-chart caller must render DS::DonutRing inline (docs/llm-guides/design-system.md#donut-rings):
      #{callers_missing_ring.join("\n")}
    MESSAGE
  end

  test "donut_chart_controller.js does not import d3 or build SVG paths" do
    source = Rails.root.join(CONTROLLER_PATH).read

    refute_match D3_IMPORT, source, "#{CONTROLLER_PATH} must not import d3"
    refute_match(/createElementNS/, source, "#{CONTROLLER_PATH} must adopt DS::DonutRing SSR SVG instead of creating SVG nodes")
  end

  test "the check catches hand-rolled donut rings and d3 imports" do
    [
      %(<svg viewBox="0 0 100 100" data-ssr="true">),
      %(<path class="visible-path" d="M0,0Z" />),
      %(<g class="arc pointer-events-auto" data-segment-id="1">),
      %(function buildArcPath({ innerRadius, outerRadius }) {),
      %(function cornerTangents(x0, y0, x1, y1, r1, rc, cw) {)
    ].each do |line|
      assert HAND_ROLLED.any? { |pattern| line.match?(pattern) }, "missed: #{line}"
    end

    [
      %(import * as d3 from "d3";),
      %(import { arc } from "d3-shape";)
    ].each do |line|
      assert_match D3_IMPORT, line
    end
  end

  test "the check allows DS::DonutRing and DOM queries in the controller" do
    [
      %(<%= render DS::DonutRing.new(segments: segments) %>),
      %(this.chartContainerTarget.querySelectorAll("path.visible-path")),
      %(this.chartContainerTarget.querySelectorAll("g.arc"))
    ].each do |line|
      refute HAND_ROLLED.any? { |pattern| line.match?(pattern) }, "false positive: #{line}"
    end
  end

  private
    def hand_rolled_rings
      @hand_rolled_rings ||= Dir.glob(GLOBS.map { |glob| Rails.root.join(glob).to_s }).sort.flat_map do |path|
        relative = Pathname.new(path).relative_path_from(Rails.root).to_s
        next [] if PARTS.include?(relative)

        File.readlines(path).each.with_index(1).filter_map do |line, number|
          "#{relative}:#{number}: #{line.strip}" if HAND_ROLLED.any? { |pattern| line.match?(pattern) }
        end
      end
    end
end
