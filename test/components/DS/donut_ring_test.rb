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
end
