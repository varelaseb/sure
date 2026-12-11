require "test_helper"

class DS::DonutRingTest < ViewComponent::TestCase
  test "renders a full-circle inline SSR ring for a single unused segment" do
    segments = [ { id: "unused", color: "var(--budget-unallocated-fill)", amount: 1 } ]
    render_inline(DS::DonutRing.new(segments: segments))

    assert_selector "svg[data-ssr='true'][viewbox='0 0 100 100']"
    assert_selector "g.arc[data-segment-id='unused'] path.visible-path[fill='var(--budget-unallocated-fill)'][data-original-color='var(--budget-unallocated-fill)']", count: 1

    path_d = page.find("path.visible-path")[:d]
    assert path_d.start_with?("M"), "expected SVG path to start with M, got #{path_d.inspect}"
    assert path_d.end_with?("Z"), "expected SVG path to close with Z, got #{path_d.inspect}"
    assert_operator path_d.scan("A").size, :>=, 4, "expected outer and inner full-circle arcs"
  end

  test "sorts overage first, categories descending, and unused last while widening tiny slices" do
    segments = [
      { id: "unused", color: "var(--budget-unallocated-fill)", amount: 500 },
      { id: "small", color: "#111111", amount: 0.01 },
      { id: "large", color: "#222222", amount: 400 },
      { id: "zero", color: "#333333", amount: 0 },
      { id: "overage", color: "var(--color-destructive)", amount: 50 }
    ]

    render_inline(DS::DonutRing.new(segments: segments))

    rendered_ids = page.all("path.visible-path").map { |el| el["data-segment-id"] }
    assert_equal %w[overage large small unused], rendered_ids

    page.all("path.visible-path").each do |path|
      assert path[:d].present? && path[:d].start_with?("M") && path[:d].end_with?("Z")
      refute_includes path[:d], "NaN"
    end
  end

  test "handles empty or all-zero segments without error" do
    render_inline(DS::DonutRing.new(segments: []))
    assert_selector "svg[data-ssr='true']"
    assert_no_selector "path.visible-path"
  end

  test "applies segment_opacity to regular hex and rgb segments while passing unused, overage, and CSS variables through" do
    segments = [
      { id: "cat_hex", color: "#407706", amount: 60 },
      { id: "cat_short", color: "#0f8", amount: 20 },
      { id: "cat_rgb", color: "rgb(10, 20, 30)", amount: 15 },
      { id: "cat_var", color: "var(--color-primary)", amount: 10 },
      { id: "overage", color: "var(--color-destructive)", amount: 5 },
      { id: "unused", color: "#cccccc", amount: 25 }
    ]

    render_inline(DS::DonutRing.new(segments: segments, segment_height: 5, segment_opacity: 0.2))

    assert_selector "path.visible-path[data-segment-id='cat_hex'][fill='rgba(64, 119, 6, 0.2)'][data-original-color='rgba(64, 119, 6, 0.2)']"
    assert_selector "path.visible-path[data-segment-id='cat_short'][fill='rgba(0, 255, 136, 0.2)']"
    assert_selector "path.visible-path[data-segment-id='cat_rgb'][fill='rgba(10, 20, 30, 0.2)']"
    assert_selector "path.visible-path[data-segment-id='cat_var'][fill='var(--color-primary)']"
    assert_selector "path.visible-path[data-segment-id='overage'][fill='var(--color-destructive)']"
    assert_selector "path.visible-path[data-segment-id='unused'][fill='#cccccc']"
  end

  test "supports custom overage_segment_id for loan repayment ring" do
    segments = [
      { id: "paid", color: "var(--color-warning)", amount: 0.17 },
      { id: "unused", color: "var(--budget-unused-fill)", amount: 0.83 }
    ]

    render_inline(DS::DonutRing.new(segments: segments, overage_segment_id: "paid"))

    rendered_ids = page.all("path.visible-path").map { |el| el["data-segment-id"] }
    assert_equal %w[paid unused], rendered_ids
    assert_selector "path.visible-path[data-segment-id='paid'][fill='var(--color-warning)']"
  end
end
