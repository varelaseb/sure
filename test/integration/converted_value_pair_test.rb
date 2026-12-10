require "test_helper"

# Net worth and its totals show both values of a converted figure, the
# signed-in user's primary first (docs/specs/currency-conversion.spec.html#primary-shows).
# Home shows no net worth (docs/specs/home.spec.html#non-goals); Reports'
# net worth section and the account sidebar hold these figures.
class ConvertedValuePairTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  COP_RATE = BigDecimal("0.00040706")

  setup do
    ExchangeRate.stubs(:provider).returns(nil)
    @user = users(:empty)
    @family = @user.family
    @family.update!(currency: "CAD")
    ExchangeRate.create!(from_currency: "COP", to_currency: "CAD", date: Date.current, rate: COP_RATE)
    # Reports shows its sections once the family has a transaction; this
    # account adds nothing to any total.
    spending = create_account("Spending", 0, "CAD")
    create_transaction(account: spending, currency: "CAD", amount: 10)
    sign_in @user
  end

  # docs/specs/currency-conversion.spec.html#acceptance-both-on-net-worth
  test "net worth shows its conservative value with its market value beside it, named market" do
    accounts_in_cad_and_cop

    get reports_path

    assert_select "[data-section-key=net_worth] p", text: "#{cad(@conservative)} #{market_word(@market)}"
  end

  # docs/specs/currency-conversion.spec.html#acceptance-pick-market
  test "after picking Market, net worth leads with market, conservative beside it" do
    accounts_in_cad_and_cop
    patch user_path(@user), params: { user: { redirect_to: "preferences", converted_amounts: "market" } }

    get reports_path

    assert_select "[data-section-key=net_worth] p", text: "#{cad(@market)} #{I18n.t("ds.value_pair.other.conservative", amount: cad(@conservative))}"
  end

  # docs/specs/currency-conversion.spec.html#acceptance-group-total
  test "the cash group total shows its conservative value with its market value beside it" do
    create_account("Ahorros", 1_000_000, "COP")

    get reports_path

    pair = "#{cad(COP_RATE * 1_000_000 / BigDecimal("1.1"))} #{market_word(COP_RATE * 1_000_000)}"
    assert_select "[data-section-key=net_worth] td", text: pair
    assert_select "#asset_depository summary p", text: pair
  end

  # docs/specs/currency-conversion.spec.html#acceptance-one-value
  test "with only CAD accounts net worth shows one value" do
    create_account("Chequing", 8_420, "CAD")

    get reports_path

    assert_select "[data-section-key=net_worth] p", text: cad(8_420)
    assert_no_match(/ market\b/, response.body)
  end

  private
    def accounts_in_cad_and_cop
      create_account("Chequing", 500, "CAD")
      create_account("Ahorros", 1_000_000, "COP")
      @market = 500 + COP_RATE * 1_000_000
      @conservative = 500 + COP_RATE * 1_000_000 / BigDecimal("1.1")
    end

    def create_account(name, balance, currency)
      @family.accounts.create!(name: name, balance: balance, currency: currency, accountable: Depository.new)
    end

    def cad(amount)
      Money.new(amount, "CAD").format
    end

    def market_word(amount)
      I18n.t("ds.value_pair.other.market", amount: cad(amount))
    end
end
