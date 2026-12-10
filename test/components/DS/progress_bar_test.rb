require "test_helper"

class DS::ProgressBarTest < ViewComponent::TestCase
  test "fills the track to the percent, as a labelled progressbar" do
    render_inline(DS::ProgressBar.new(percent: 40, label: "40% paid down"))

    assert_selector "div[role='progressbar'][aria-valuenow='40'][aria-valuemin='0'][aria-valuemax='100'][aria-label='40% paid down']"
    assert_selector "div[role='progressbar'] > span[style='width: 40%']"
  end

  test "clamps the percent to 0..100" do
    render_inline(DS::ProgressBar.new(percent: 140, label: "Over"))
    assert_selector "[aria-valuenow='100'] > span[style='width: 100%']"

    render_inline(DS::ProgressBar.new(percent: -5, label: "Under"))
    assert_selector "[aria-valuenow='0'] > span[style='width: 0%']"
  end

  test "tone colors the fill and size sets the height" do
    render_inline(DS::ProgressBar.new(percent: 10, label: "Behind", tone: :warning, size: :lg))

    assert_selector "div.h-2\\.5 > span.bg-warning"
  end

  test "passes class and data through to the track" do
    render_inline(DS::ProgressBar.new(percent: 10, label: "Paid down", class: "mt-3", data: { testid: "bar" }))

    assert_selector "div.mt-3.h-2[data-testid='bar']"
  end
end
