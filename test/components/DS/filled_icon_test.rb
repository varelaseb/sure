require "test_helper"

class DS::FilledIconTest < ViewComponent::TestCase
  test "text fallback renders one letter by default" do
    render_inline(DS::FilledIcon.new(text: "Example"))

    assert_text "E"
    assert_no_text "Ex"
  end

  test "text fallback can render multiple initials when requested" do
    render_inline(DS::FilledIcon.new(text: "EX", text_length: 2))

    assert_text "EX"
  end

  test "accepts extra container classes" do
    render_inline(DS::FilledIcon.new(text: "EX", text_length: 2, class_name: "w-full h-full"))

    assert_selector ".w-full.h-full", text: "EX"
  end

  test "a solid variant keeps its background and takes hex_color for the icon alone" do
    render_inline(DS::FilledIcon.new(variant: :container, icon: "icon-assistant", icon_custom: true, hex_color: "var(--color-violet-500)"))

    assert_selector "div.bg-container-inset[style='color: var(--color-violet-500);'] svg.text-current"
  end

  test "a solid variant without hex_color carries no inline style" do
    render_inline(DS::FilledIcon.new(variant: :container, icon: "target"))

    assert_selector "div.bg-container-inset:not([style])"
  end
end
