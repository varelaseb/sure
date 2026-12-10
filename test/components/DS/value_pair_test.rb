require "test_helper"

# docs/specs/currency-conversion.spec.html#primary-shows
class DS::ValuePairTest < ViewComponent::TestCase
  setup do
    @values = { conservative: Money.new(11_610.65, "CAD"), market: Money.new(12_054.72, "CAD") }
  end

  test "draws the primary, then the other smaller and duller with its word" do
    render_inline(DS::ValuePair.new(values: @values, primary: :conservative, primary_class: "text-2xl"))

    assert_selector "span > span.text-2xl:first-child", text: fmt(11_610.65)
    assert_selector "span > span.text-sm.text-secondary:last-child", text: "#{fmt(12_054.72)} market"
  end

  test "leads with market when market is primary, naming conservative" do
    render_inline(DS::ValuePair.new(values: @values, primary: :market, size: :sm))

    assert_selector "span > span:first-child", text: fmt(12_054.72)
    assert_selector "span > span.text-xs.text-secondary:last-child", text: "#{fmt(11_610.65)} conservative"
  end

  test "a figure whose two values agree shows one value" do
    same = Money.new(500, "CAD")
    render_inline(DS::ValuePair.new(values: { conservative: same, market: same }, primary: :conservative))

    assert_selector "span > span", count: 1
    assert_text fmt(500)
    assert_no_text "market"
  end

  test "reads the signed-in user's primary value by default" do
    Current.stubs(:primary_value).returns(:market)
    render_inline(DS::ValuePair.new(values: @values))

    assert_selector "span > span:first-child", text: fmt(12_054.72)
  end

  private
    def fmt(amount)
      Money.new(amount, "CAD").format
    end
end
