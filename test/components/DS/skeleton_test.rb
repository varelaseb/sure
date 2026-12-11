# frozen_string_literal: true

require "test_helper"

# docs/specs/navigation.spec.html#loading-skeleton-rule
class DS::SkeletonTest < ViewComponent::TestCase
  test "renders a decorative reduced-motion line by default" do
    render_inline(DS::Skeleton.new)

    assert_selector "div.bg-loader.motion-reduce\\:animate-none.rounded-md.h-4.w-full[aria-hidden='true']"
  end

  test "omits conflicting default size and radius utilities when caller overrides them" do
    render_inline(DS::Skeleton.new(class: "h-7 w-44 rounded-none"))

    el = page.find("div[aria-hidden='true']")
    classes = el[:class].split
    assert_includes classes, "bg-loader"
    assert_includes classes, "motion-reduce:animate-none"
    assert_includes classes, "h-7"
    assert_includes classes, "w-44"
    assert_includes classes, "rounded-none"
    refute_includes classes, "h-4"
    refute_includes classes, "w-full"
    refute_includes classes, "rounded-md"
  end

  test "renders pill, circle, and block variants" do
    render_inline(DS::Skeleton.new(variant: :pill))
    assert_selector "div.bg-loader.motion-reduce\\:animate-none.rounded-full.h-6.w-16[aria-hidden='true']"

    render_inline(DS::Skeleton.new(variant: :circle, class: "size-11"))
    assert_selector "div.bg-loader.motion-reduce\\:animate-none.shrink-0.rounded-full.size-11[aria-hidden='true']"
    assert_no_selector "div.size-10"

    render_inline(DS::Skeleton.new(variant: :block, class: "h-12"))
    assert_selector "div.bg-loader.motion-reduce\\:animate-none.rounded-xl.w-full.h-12[aria-hidden='true']"
    assert_no_selector "div.h-24"
  end

  test "renders a hollow ring with bg-container cutout" do
    render_inline(DS::Skeleton.new(variant: :ring))

    assert_selector "div.bg-loader.motion-reduce\\:animate-none.rounded-full.size-44.p-5[aria-hidden='true'] > div.size-full.rounded-full.bg-container"
  end

  test "renders a DS::Card shell with default lines or caller block" do
    render_inline(DS::Skeleton.new(variant: :card))

    assert_selector "section.bg-container.rounded-xl.shadow-border-xs[aria-hidden='true']"
    assert_selector "section .bg-loader.motion-reduce\\:animate-none", count: 3

    render_inline(DS::Skeleton.new(variant: :card, flush: true)) do
      vc_test_controller.view_context.render(DS::Skeleton.new(variant: :row))
    end

    assert_selector "section.bg-container.rounded-xl.shadow-border-xs[aria-hidden='true']"
    assert_no_selector "section.p-5"
    assert_selector "section .bg-loader.motion-reduce\\:animate-none", count: 3
  end

  test "renders a row variant with default layout or caller block" do
    render_inline(DS::Skeleton.new(variant: :row))

    assert_selector "div.flex.items-center.justify-between[aria-hidden='true']"
    assert_selector "div .bg-loader.motion-reduce\\:animate-none", count: 3
  end

  test "raises on an unknown variant" do
    error = assert_raises(ArgumentError) { DS::Skeleton.new(variant: :unknown) }
    assert_match(/Invalid variant/, error.message)
  end
end
