# frozen_string_literal: true

require "test_helper"

# DS::Skeleton is the one part that draws loading skeleton placeholders across
# Sure (docs/specs/navigation.spec.html#loading-skeleton-rule). Views,
# components, helpers, and scripts must not hand-roll `bg-loader` blocks or
# pulsing placeholder surfaces outside DS::Skeleton.
class SkeletonTest < ActiveSupport::TestCase
  GLOBS = %w[
    app/views/**/*.erb
    app/components/**/*.{rb,erb,js}
    app/helpers/**/*.rb
    app/javascript/**/*.js
  ].freeze
  PART = "app/components/DS/skeleton.rb"

  SURFACE_BG = /bg-(?:surface-inset|container-inset|tertiary|secondary|gray-\d+|neutral-\d+|zinc-\d+|slate-\d+)/

  HAND_ROLLED = [
    /(?<!:)\bbg-loader\b/,
    /#{SURFACE_BG}[^\n]*\banimate-pulse\b/,
    /\banimate-pulse\b[^\n]*#{SURFACE_BG}/,
    /\b(?:skeleton|placeholder)\b[^\n]*\banimate-pulse\b/i,
    /\banimate-pulse\b[^\n]*\b(?:skeleton|placeholder)\b/i
  ].freeze

  test "only DS::Skeleton draws loading skeleton placeholders" do
    assert_empty hand_rolled_skeletons, <<~MESSAGE
      Render DS::Skeleton for loading placeholders (docs/llm-guides/design-system.md#loading-skeletons):
      #{hand_rolled_skeletons.join("\n")}
    MESSAGE
  end

  test "the check catches hand-rolled skeleton blocks" do
    [
      %(<div class="w-16 h-6 bg-loader rounded-full animate-pulse"></div>),
      %(<div class="w-6 h-px bg-loader"></div>),
      %(skeleton.className = "h-4 w-24 rounded-md bg-container-inset animate-pulse";),
      %(<div class="animate-pulse bg-surface-inset h-8 rounded-xl"></div>),
      %(<div class="placeholder animate-pulse h-4 w-24"></div>)
    ].each do |line|
      assert HAND_ROLLED.any? { |pattern| line.match?(pattern) }, "missed: #{line}"
    end
  end

  test "the check allows DS::Skeleton and non-skeleton pulses" do
    [
      %(<%= render DS::Skeleton.new(class: "h-4 w-24") %>),
      %(<p class="text-destructive text-sm animate-pulse">Deletion in progress</p>),
      %(<span class="group-hover:bg-loader group-focus-visible:bg-loader"></span>),
      %(<div class="w-2 h-2 bg-inverse rounded-full animate-pulse"></div>),
      %(<%= icon "loader", class: "animate-pulse" %>)
    ].each do |line|
      refute HAND_ROLLED.any? { |pattern| line.match?(pattern) }, "false positive: #{line}"
    end
  end

  private
    def hand_rolled_skeletons
      @hand_rolled_skeletons ||= Dir.glob(GLOBS.map { |glob| Rails.root.join(glob).to_s }).sort.flat_map do |path|
        relative = Pathname.new(path).relative_path_from(Rails.root).to_s
        next [] if relative == PART

        File.readlines(path).each.with_index(1).filter_map do |line, number|
          "#{relative}:#{number}: #{line.strip}" if HAND_ROLLED.any? { |pattern| line.match?(pattern) }
        end
      end
    end
end
