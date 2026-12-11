require "test_helper"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

# Home's cards (docs/specs/home.spec.html#acceptance). December 10, 2027:
# incomes on the 7th and the 22nd put the next one on the 22nd.
class PagesControllerHomeCardsTest < ActionDispatch::IntegrationTest
  include DebtGoalsTestHelper
  TODAY = Date.new(2027, 12, 10)

  setup do
    @user = users(:family_admin)
    @family = @user.family
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => true))
    @family.recurring_transactions.destroy_all
    @debt_family = @family
    ensure_tailwind_build
  end

  test "Home shows the data line, the pace card, To review, the top goal and the next income, in that order, and no chart" do
    travel_to TODAY do
      sign_in @user
      with_budget
      create_income("Payroll", amount: 2_430, on: TODAY.change(day: 22))
      assert_operator uncategorized_count, :>, 0

      get root_path

      assert_response :success
      order = %w[home-data-line pace-card home-review home-goal home-income].map { |id| response.body.index(%(data-testid="#{id}")) }
      assert order.all?, "missing a card: #{order.inspect}"
      assert_equal order.sort, order
      assert_select "[data-controller~='time-series-chart'], [data-controller~='donut-chart'], [data-controller~='bar-chart'], svg[data-chart]", count: 0
      assert_select "[data-section-key]", count: 0
    end
  end

  test "with every source brought in within the last day, the data line says when the oldest was, with no warning" do
    sign_in @user
    sync_sources(3.hours.ago, 30.minutes.ago)

    get root_path

    assert_select "[data-testid=home-data-line]", text: "Updated 3h ago"
    assert_select "[data-testid=home-data-line] .text-warning", count: 0
  end

  test "a source last brought in five days ago is named in the data line's warning" do
    sign_in @user
    bank = sync_sources(5.days.ago, 1.hour.ago).first

    get root_path

    assert_select "[data-testid=home-data-line]", text: "#{bank}: 5 days old"
    assert_select "[data-testid=home-data-line] .text-warning", count: 1
    assert_select "[data-testid=home-data-line][href=?]", accounts_path
  end

  test "an account filled by import is a source, by its latest import" do
    sign_in @user
    sync_sources(1.hour.ago)
    account = @family.accounts.create!(name: "Bancolombia", balance: 0, currency: "USD", accountable: Depository.new)
    import = @family.imports.create!(type: "TransactionImport", account: account, status: "complete")
    import.update_columns(updated_at: 4.days.ago)

    get root_path

    assert_select "[data-testid=home-data-line]", text: "Bancolombia: 4 days old"
  end

  test "pressing To review opens a new chat asking the assistant to help categorize those transactions" do
    sign_in @user
    count = uncategorized_count
    assert_operator count, :>, 0
    ask = "Help me categorize my #{count} uncategorized transactions."

    get root_path

    assert_select "[data-testid=home-review]", text: /#{count} to categorize/
    assert_select "[data-testid=home-review] form[action=?][method=post]", chats_path do
      assert_select "input[name='chat[content]'][value=?]", ask
    end

    assert_difference -> { @user.chats.count }, 1 do
      post chats_path, params: { chat: { content: ask } }
    end
    chat = @user.chats.order(:created_at).last
    assert_redirected_to chat_path(chat, thinking: true)
    assert_equal ask, chat.messages.where(type: "UserMessage").first.content
  end

  test "with every transaction categorized, Home shows the pace card and no To review card" do
    travel_to TODAY do
      sign_in @user
      with_budget
      Transaction.where(category_id: nil).update_all(category_id: categories(:food_and_drink).id)
      assert_equal 0, uncategorized_count

      get root_path

      assert_select "[data-testid=pace-card]"
      assert_select "[data-testid=pace-verdict]"
      assert_select "[data-testid=home-review]", count: 0
    end
  end

  test "pressing the top goal opens Goals, the goal the card named first in its order" do
    sign_in @user
    assert_operator @family.goals.where(state: "active").count, :>=, 2

    get root_path
    named = css_select("[data-testid=home-goal] .truncate").first.text.strip
    href = css_select("[data-testid=home-goal] a").first["href"]
    assert_equal goals_path, href

    get href
    assert_response :success
    assert_equal named, css_select("[data-goal-name]").first["data-goal-name"]
  end

  test "the top goal's ring shows its percent" do
    sign_in @user

    get root_path

    meta = css_select("[data-testid=home-goal] .privacy-sensitive").first.text
    percent = meta[/\d+%/]
    assert percent, "the meta line names no percent: #{meta}"
    assert_select "[data-testid=home-goal] svg + div", text: percent
  end

  test "on highest rate first the top goal card names the debt goal with the highest rate" do
    sign_in @user
    @family.goals.update_all(state: "archived")
    create_debt_goal(create_card(name: "Alpha card", apr: 12))
    create_debt_goal(create_card(name: "Zeta card", apr: 24))

    get root_path

    assert_select "[data-testid=home-goal] .truncate", text: "Zeta card"
  end

  test "on my order the top goal card names the goal the owner put first" do
    sign_in @user
    @family.goals.update_all(state: "archived")
    create_debt_goal(create_card(name: "High card", apr: 24))
    low = create_debt_goal(create_card(name: "Low card", apr: 12))
    order = Goal::Order.new(@family)
    order.debt_strategy = "my_order"
    assert Goal::Order.new(@family.reload).move_up(low)

    get root_path

    assert_select "[data-testid=home-goal] .truncate", text: "Low card"
  end

  test "with no goal, the top goal card offers to set one" do
    sign_in @user
    @family.goals.destroy_all

    get root_path

    assert_select "[data-testid=home-no-goal]", text: /Top goal\s*No goal yet/
    assert_select "[data-testid=home-no-goal] a", count: 1
    assert_select "[data-testid=home-no-goal] a[href=?]", new_goal_path, text: "Set a goal"
    assert_select "[data-testid=home-goal]", count: 0
  end

  test "with incomes expected on the 7th and the 22nd, on the 10th the next income card names the one on the 22nd" do
    travel_to TODAY do
      sign_in @user
      create_income("Freelance", amount: 600, on: TODAY.change(day: 7) + 1.month)
      payroll = create_income("Payroll", amount: 2_430, on: TODAY.change(day: 22))

      get root_path

      assert_select "[data-testid=home-income]", text: /Payroll.*\$2,430 · Dec 22/m
      assert_select "[data-testid=home-income] a[href=?][data-turbo-frame=drawer]", bill_path(payroll)
    end
  end

  test "Home caches data freshness, goal backing math, and uncategorized count and invalidates on updates" do
    sign_in @user
    memory_store = ActiveSupport::Cache::MemoryStore.new
    Rails.stubs(:cache).returns(memory_store)

    first_sql = []
    ActiveSupport::Notifications.subscribed(->(*, payload) { first_sql << payload[:sql] unless payload[:cached] }, "sql.active_record") do
      get root_path
    end
    assert_response :success
    assert_operator first_sql.count { |sql| sql.include?("_items") }, :>=, 10
    assert_operator first_sql.count { |sql| sql.include?('SUM("entries"."amount")') }, :>=, 1

    warm_sql = []
    ActiveSupport::Notifications.subscribed(->(*, payload) { warm_sql << payload[:sql] unless payload[:cached] }, "sql.active_record") do
      get root_path
    end
    assert_response :success
    assert_equal 0, warm_sql.count { |sql| sql.include?("_items") }, "warm Home should skip provider *_items scans"
    assert_equal 0, warm_sql.count { |sql| sql.include?('SUM("entries"."amount")') }, "warm Home should reuse cached goal backing math"
    assert_equal 0, warm_sql.count { |sql| sql.include?("SUM(balances.net_market_flows)") }, "warm Home should reuse cached goal balance flows"
    assert_equal 0, warm_sql.count { |sql| sql.include?('COUNT(DISTINCT "entries"."id")') }, "warm Home should reuse cached uncategorized count"

    # Creating an uncategorized transaction invalidates Home's cached uncategorized count immediately.
    before_count = uncategorized_count
    Entry.create!(
      account: accounts(:depository),
      entryable: Transaction.new,
      date: Date.current,
      name: "New Uncategorized Coffee",
      amount: 6.50,
      currency: "USD"
    )

    get root_path
    assert_response :success
    assert_select "[data-testid=home-review]", text: /#{before_count + 1} to categorize/
  end

  private
    def uncategorized_count
      @family.entries.joins(:account).merge(Account.annotatable_by(@user)).uncategorized_transactions.count
    end

    def with_budget
      @family.budgets.create!(start_date: TODAY.beginning_of_month, end_date: TODAY.end_of_month,
                              budgeted_spending: 3_100, expected_income: 5_000, currency: "USD")
    end

    # A declared monthly income, its next payday `on`.
    def create_income(name, amount:, on:)
      @family.recurring_transactions.create!(
        name: name, account: accounts(:depository), amount: -amount, currency: "USD", bill_type: "income",
        expected_day_of_month: on.day, anchor_date: on, last_occurrence_date: on, next_expected_date: on,
        status: "active", manual: true
      )
    end

    # Gives the family's bank connections one completed sync each, at the
    # given times, and returns their names in that order.
    def sync_sources(*times)
      Sync.where(syncable_type: Provider::Factory.connection_declarations.map { |p| p[:type] }).delete_all
      connections = ProviderConnectionStatus.for_family(@family).reject { |c| c[:scheduled_for_deletion] }
      assert_operator connections.size, :>=, times.size, "the fixtures have too few bank connections"
      connections.each_with_index.map do |connection, i|
        at = times[i] || times.last
        Sync.create!(syncable_type: connection[:provider_type], syncable_id: connection[:id], status: "completed", completed_at: at, created_at: at)
        connection.dig(:institution, :name)
      end
    end
end
