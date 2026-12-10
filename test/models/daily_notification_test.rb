require "test_helper"
require Rails.root.join("test/support/web_push_test_helper")

class DailyNotificationTest < ActiveJob::TestCase
  include EntriesTestHelper
  include WebPushTestHelper

  ZONE = "America/New_York"
  # A Tuesday; 13:00 UTC is 8 am in New York.
  TUESDAY = Date.new(2026, 11, 17)

  setup do
    @user = users(:family_admin)
    @family = @user.family
    enable_web_push_preview(@user)
    WebPush::Client.stubs(:configured?).returns(true)
    @subscription = register_web_push(user: @user)
    @subscription.session.remember_time_zone!(ZONE)
    @category = @family.categories.create!(name: "Dining out", color: "#101010", lucide_icon: "circle")
    @checking = accounts(:depository)
    Goal.where(family: @family).update_all(state: "archived")
  end

  test "a category way over its budget is told at the send hour, by name, with no amount" do
    at(TUESDAY, 8) do
      budget = budget_with(@category => 100)
      create_transaction(account: @checking, category: @category, amount: 150, date: Date.current)

      notification = assert_sent
      assert_equal [ "way_over" ], other_than_pace(notification)
      payload = notification.payload
      assert_equal "Way over budget: Dining out", payload[:title]
      assert_equal "/budgets/#{Budget.date_to_param(budget.start_date)}", payload[:data][:path]
      assert_no_match(/150|100|\$/, payload.values_at(:title, :body).join(" "))
    end
  end

  test "a category under one and a half times its budget is not way over" do
    at(TUESDAY, 8) do
      budget_with(@category => 100)
      create_transaction(account: @checking, category: @category, amount: 149, date: Date.current)

      assert_empty other_than_pace(assert_checked)
    end
  end

  test "way over is told once a month for each category" do
    at(TUESDAY, 8) do
      budget_with(@category => 100)
      create_transaction(account: @checking, category: @category, amount: 150, date: Date.current)
      assert_equal [ "way_over" ], other_than_pace(assert_sent)
    end
    at(TUESDAY + 1, 8) { assert_empty other_than_pace(assert_checked) }
  end

  test "a bill due tomorrow is told by name, with the account short for it" do
    at(TUESDAY, 8) do
      create_transaction(account: @checking, amount: 10, date: Date.current - 1)
      @checking.update_columns(balance: 100)
      bill("Rent", 1460, Date.current + 1)

      notification = assert_sent
      assert_equal [ "payment_due" ], kinds(notification)
      assert_equal "Payment due tomorrow: Rent. #{@checking.name} is short for Rent", notification.payload[:title]
      assert_equal "/bills", notification.payload[:data][:path]
    end
  end

  test "a bill the account covers is told without a shortfall" do
    at(TUESDAY, 8) do
      create_transaction(account: @checking, amount: 10, date: Date.current - 1)
      @checking.update_columns(balance: 5000)
      bill("Rent", 1460, Date.current + 1)

      assert_equal "Payment due tomorrow: Rent", assert_sent.payload[:title]
    end
  end

  test "a statement ready to upload is told each day by account, with no amount, and opens Statements" do
    statements_ready_from(5)

    at(TUESDAY, 8) do
      notification = assert_sent
      assert_equal [ "statements_to_upload" ], kinds(notification)
      payload = notification.payload
      assert_equal "Statements ready to upload: #{@checking.name}", payload[:title]
      assert_equal "/account_statements", payload[:data][:path]
      assert_no_match(/\d/, payload[:title])
    end
    at(TUESDAY + 1, 8) do
      assert_equal "Statements ready to upload: #{@checking.name}", assert_sent.payload[:title]
    end
  end

  test "nothing is told of a statement before the statement day" do
    statements_ready_from(TUESDAY.day + 1)

    at(TUESDAY, 8) { assert_not assert_checked.told? }
  end

  test "a statement is no longer told once it is in" do
    statements_ready_from(5)
    at(TUESDAY, 8) { assert_equal [ "statements_to_upload" ], kinds(assert_sent) }

    october = TUESDAY.prev_month.beginning_of_month
    statement = AccountStatement.create_from_upload!(
      family: @family, account: @checking,
      file: uploaded_file(filename: "statement.csv", content_type: "text/csv",
                          content: "date,amount\n#{october},1\n#{october.end_of_month},2\n")
    )
    statement.update!(period_start_on: october, period_end_on: october.end_of_month)

    at(TUESDAY + 1, 8) { assert_not assert_checked.told? }
  end

  test "a goal that turns Behind is told once, and again only after it was back on track" do
    goal = goals(:vacation_italy)
    goal.update_columns(state: "active")

    Goal.any_instance.stubs(:behind_pace?).returns(true)
    at(TUESDAY, 8) do
      notification = assert_sent
      assert_equal [ "behind_on_savings" ], kinds(notification)
      assert_equal "Behind on savings: #{goal.name}", notification.payload[:title]
      assert_equal "/goals/#{goal.id}", notification.payload[:data][:path]
    end
    at(TUESDAY + 1, 8) { assert_empty kinds(assert_checked) }

    Goal.any_instance.stubs(:behind_pace?).returns(false)
    at(TUESDAY + 2, 8) { assert_empty kinds(assert_checked) }

    Goal.any_instance.stubs(:behind_pace?).returns(true)
    at(TUESDAY + 3, 8) { assert_equal [ "behind_on_savings" ], kinds(assert_sent) }
  end

  test "Monday recaps how many categories are over and under, naming the ones over" do
    groceries = @family.categories.create!(name: "Groceries test", color: "#202020", lucide_icon: "circle")
    travel = @family.categories.create!(name: "Travel test", color: "#303030", lucide_icon: "circle")
    monday = TUESDAY - 1

    at(monday, 8) do
      budget_with(@category => 100, groceries => 100, travel => 100)
      create_transaction(account: @checking, category: @category, amount: 120, date: Date.current)
      create_transaction(account: @checking, category: groceries, amount: 20, date: Date.current)

      notification = assert_sent
      assert_equal [ "weekly_recap" ], other_than_pace(notification)
      assert_equal "Weekly recap: 1 over budget, 2 under. Over: Dining out", line(notification, "weekly_recap")
      assert_equal "/budgets/#{Budget.date_to_param(Date.current)}", item(notification, "weekly_recap")["path"]
    end
  end

  test "no recap on other days" do
    at(TUESDAY, 8) do
      budget_with(@category => 100)
      create_transaction(account: @checking, category: @category, amount: 120, date: Date.current)

      assert_empty other_than_pace(assert_checked)
    end
  end

  test "one notification a day leads with Way over and lists Payment due under it" do
    at(TUESDAY, 8) do
      budget_with(@category => 100)
      create_transaction(account: @checking, category: @category, amount: 150, date: Date.current)
      bill("Rent", 15, Date.current + 1)

      notification = nil
      assert_enqueued_jobs 1, only: DeliverInsightNotificationJob do
        notification = assert_sent
      end
      assert_equal %w[way_over payment_due], other_than_pace(notification)
      assert_equal "Way over budget: Dining out", notification.payload[:title]
      assert_equal "Payment due tomorrow: Rent", notification.payload[:body].lines.first.chomp

      assert_nil DailyNotification.send_due!(@user, now: Time.current + 15.minutes)
      assert_equal 1, @user.daily_notifications.count
    end
  end

  test "nothing goes outside the send hour" do
    at(TUESDAY, 9) do
      bill("Rent", 15, Date.current + 1)
      assert_nil DailyNotification.send_due!(@user, now: Time.current)
    end
  end

  test "the send hour follows the phone's time zone" do
    @subscription.session.remember_time_zone!("Asia/Tokyo")
    travel_to Time.find_zone("Asia/Tokyo").local(2026, 11, 17, 8) do
      bill("Rent", 15, Time.current.in_time_zone("Asia/Tokyo").to_date + 1)

      notification = DailyNotification.send_due!(@user, now: Time.current)
      assert notification.told?
      assert_equal "Asia/Tokyo", notification.time_zone
      assert_equal Date.new(2026, 11, 17), notification.sent_on
    end
  end

  test "the trial alternates 8 am and 2 pm a week at a time for eight weeks" do
    start = TUESDAY - 8.weeks
    @user.daily_notifications.create!(sent_on: start, send_hour: 8, time_zone: ZONE)

    hours = (0...8).map { |week| DailyNotification.send_hour_for(@user, start + week.weeks) }
    assert_equal [ 8, 14, 8, 14, 8, 14, 8, 14 ], hours
    assert_equal 8, DailyNotification.send_hour_for(@user, Date.current), "with no history the trial starts at 8 am"
  end

  test "after the trial the hour opened the larger share of is kept, 8 am on a tie" do
    start = TUESDAY - 8.weeks
    history(start, 8, opened: [ true, false, false, false ])
    history(start + 1.week, 14, opened: [ true, true, false, false ])
    assert_equal 14, DailyNotification.send_hour_for(@user, TUESDAY)

    @user.daily_notifications.where(send_hour: 8, opened_at: nil).limit(1).update_all(opened_at: Time.current)
    assert_equal 8, DailyNotification.send_hour_for(@user, TUESDAY)
  end

  test "after the trial, with 2 pm opened more and a bill due tomorrow, it goes at 2 pm and not 8 am" do
    start = TUESDAY - 8.weeks
    history(start, 8, opened: [ false, false ])
    history(start + 1.week, 14, opened: [ true, false ])

    at(TUESDAY, 8) do
      bill("Rent", 15, Date.current + 1)
      assert_nil DailyNotification.send_due!(@user, now: Time.current)
    end
    at(TUESDAY, 14) do
      notification = DailyNotification.send_due!(@user, now: Time.current)
      assert_equal [ "payment_due" ], kinds(notification)
      assert_equal 14, notification.send_hour
    end
  end

  test "with nothing to tell, a purchase and an income send nothing" do
    at(TUESDAY, 8) do
      assert_no_enqueued_jobs only: DeliverInsightNotificationJob do
        create_transaction(account: @checking, amount: 40, date: Date.current)
        create_transaction(account: @checking, amount: -900, date: Date.current)
        notification = DailyNotification.send_due!(@user, now: Time.current)
        assert_not notification.told?
      end
      assert_empty PushDelivery.web_push
    end
  end

  test "a new insight sends nothing to the phone" do
    insight = insights(:cash_flow_warning)
    assert_no_difference -> { PushDelivery.web_push.count } do
      PushDelivery.record_for_insight!(insight)
    end
  end

  test "a press is recorded once" do
    notification = @user.daily_notifications.create!(sent_on: TUESDAY, send_hour: 8, time_zone: ZONE)
    travel_to TUESDAY.in_time_zone(ZONE).change(hour: 9) do
      notification.opened!
      notification.opened!
    end
    assert_equal TUESDAY.in_time_zone(ZONE).change(hour: 9), notification.reload.opened_at
  end

  test "the month's pace Slow down is told with how many weeks behind, with no amount, opening Home" do
    at(TUESDAY, 8) do
      slow_down_month

      notification = assert_sent
      assert_equal "off_pace", kinds(notification).first
      item = notification.items.first
      assert_equal "slow_down", item["verdict"]
      assert_equal 3, item["weeks_behind"]
      assert item["behind"].to_d.positive?, "the record keeps how far behind"
      assert_equal "Off pace: Slow down, 3 weeks behind", notification.payload[:title]
      assert_equal "/", notification.payload[:data][:path]
      assert_no_match(/\$|\d{2,}/, notification.payload.slice(:title, :body).to_json)
    end
  end

  test "Off pace goes at most once a week" do
    at(TUESDAY, 8) do
      slow_down_month
      assert_equal %w[off_pace categories_off_pace], kinds(assert_sent)
    end
    at(TUESDAY + 2, 8) { assert_not assert_checked.told?, "still Slow down, told two days before" }
  end

  test "a category behind its own pace is told by name while the month is on pace" do
    groceries = @family.categories.create!(name: "Groceries test", color: "#202020", lucide_icon: "circle")
    at(TUESDAY, 8) do
      budget = budget_with(@category => 100, groceries => 1000)
      create_transaction(account: @checking, category: @category, amount: 80, date: Date.current - 1)

      notification = assert_sent
      assert_equal [ "categories_off_pace" ], kinds(notification)
      category = notification.items.first["categories"].sole
      assert_equal [ "Dining out", "slow_down" ], category.values_at("name", "verdict")
      assert category["weeks_behind"].positive?
      assert_equal "Off pace: Dining out", notification.payload[:title]
      assert_equal "/budgets/#{Budget.date_to_param(budget.start_date)}", notification.payload[:data][:path]
    end
  end

  test "Extra money names the first goal, with no amount, and opens a filled transfer to its account" do
    goal = goals(:vacation_italy)
    at(TUESDAY, 8) do
      surplus_last_month(400)
      create_transaction(account: @checking, amount: -2000, date: Date.current - 1, name: "Paycheque")
      goal.update_columns(state: "active")

      notification = assert_sent
      assert_equal [ "extra_money" ], kinds(notification)
      assert_equal "Extra money to put toward #{goal.name}", notification.payload[:title]
      item = notification.items.first
      assert_equal "400.0", item["amount"]
      assert_equal Rails.application.routes.url_helpers.new_transfer_path(to_account_id: @checking.id, amount: "400.0"), notification.payload[:data][:path]
      assert_no_match(/400/, notification.payload.slice(:title, :body).to_json)
    end
    at(TUESDAY + 1, 8) { assert_not assert_checked.told?, "once a month" }
  end

  test "Extra money opens the goal when it has no account it is paid into" do
    goal = goals(:vacation_italy)
    goal.goal_accounts.delete_all
    goal.update_columns(state: "active")
    at(TUESDAY, 8) do
      surplus_last_month(400)
      create_transaction(account: @checking, amount: -2000, date: Date.current - 1)

      assert_equal "/goals/#{goal.id}", assert_sent.payload[:data][:path]
    end
  end

  test "Extra money names the top goal in Goals' order and opens a transfer to its debt" do
    goals(:vacation_italy).update_columns(state: "active", position: 1)
    loan = @family.accounts.create!(name: "Car loan", currency: "USD", balance: 8_000, accountable: Loan.new(interest_rate: 6))
    debt_goal = @family.goals.create!(goal_type: "debt", debt_account: loan, target_date: TUESDAY.advance(months: 6))
    assert Goal::Order.new(@family).move_up(debt_goal)
    at(TUESDAY, 8) do
      surplus_last_month(400)
      create_transaction(account: @checking, amount: -2000, date: Date.current - 1)

      notification = assert_sent
      assert_equal "Extra money to put toward #{debt_goal.name}", line(notification, "extra_money")
      assert_equal Rails.application.routes.url_helpers.new_transfer_path(to_account_id: loan.id, amount: "400.0"), item(notification, "extra_money")["path"]
    end
  end

  test "no Extra money before this month's first income" do
    goals(:vacation_italy).update_columns(state: "active")
    at(TUESDAY, 8) do
      surplus_last_month(400)
      assert_not assert_checked.told?
    end
  end

  test "the assistant words Categories off pace from the Strategy, with Sure's names and no amount" do
    use_ai_routes
    Assistant::Memory.new(@user).update(strategy: "Eating out is the first thing to cut.")
    requests = stub_ai(:notification_advice, returns: {
      lines: [ { kind: "categories_off_pace", text: "Dining is behind its pace: eat in this week, as you planned" } ]
    })

    at(TUESDAY, 8) do
      dining_behind_pace
      notification = word_it(assert_waiting_for_words)

      assert_equal "Dining is behind its pace: eat in this week, as you planned", notification.payload[:title]
      assert_includes requests.sole.input, "Eating out is the first thing to cut."
      assert_no_match(/80|100|\$/, requests.sole.input[/TODAY'S NOTIFICATION ROWS:.*?```\n\n/m])
    end
  end

  test "when the assistant does not answer in time, Off pace goes in Sure's plain words" do
    use_ai_routes
    at(TUESDAY, 8) do
      slow_down_month
      notification = assert_waiting_for_words

      perform_enqueued_jobs(only: DeliverDailyNotificationJob)
      notification.reload
      assert notification.delivered?
      assert_equal "Off pace: Slow down, 3 weeks behind", notification.payload[:title]
      assert_equal [ @subscription.id ], notification.push_deliveries.map(&:subscription_id)
    end
  end

  test "when the assistant fails, the notification goes in Sure's plain words" do
    use_ai_routes
    stub_ai(:notification_advice, raises: Ai::Error::InvalidOutput.new("unusable"))
    at(TUESDAY, 8) do
      slow_down_month
      notification = word_it(assert_waiting_for_words)
      assert_equal "Off pace: Slow down, 3 weeks behind", notification.payload[:title]
    end
  end

  test "words that drop Sure's number, add one, or carry an amount keep Sure's plain words" do
    use_ai_routes
    stub_ai(:notification_advice, returns: {
      lines: [
        { kind: "off_pace", text: "Slow down, you are 2 weeks behind" },
        { kind: "categories_off_pace", text: "Dining out is $207 behind" }
      ]
    })
    at(TUESDAY, 8) do
      slow_down_month
      notification = word_it(assert_waiting_for_words)
      assert_equal "Off pace: Slow down, 3 weeks behind", notification.payload[:title]
      assert_equal "Off pace: Dining out", notification.payload[:body]
    end
  end

  test "words that come after the notification went are not written over it" do
    use_ai_routes
    stub_ai(:notification_advice, returns: { lines: [ { kind: "off_pace", text: "Slow down: 3 weeks behind, eat in" } ] })
    at(TUESDAY, 8) do
      slow_down_month
      notification = assert_waiting_for_words
      notification.deliver!

      perform_enqueued_jobs(only: Ai::GenerationJob)
      assert_equal "Off pace: Slow down, 3 weeks behind", notification.reload.payload[:title]
    end
  end

  test "rows Sure words itself go at once, with no wait for the assistant" do
    use_ai_routes
    at(TUESDAY, 8) do
      bill("Rent", 15, Date.current + 1)
      assert_no_enqueued_jobs(only: Ai::GenerationJob) { assert assert_sent.delivered? }
    end
  end

  private
    def at(date, hour, &block)
      travel_to(Time.find_zone(ZONE).local(date.year, date.month, date.day, hour), &block)
    end

    def assert_checked
      notification = DailyNotification.send_due!(@user, now: Time.current)
      assert notification, "expected today's notification to be written"
      notification
    end

    def assert_sent
      notification = assert_checked
      assert notification.told?, "expected something to tell"
      assert_equal [ @subscription.id ], notification.push_deliveries.map(&:subscription_id)
      notification
    end

    def kinds(notification)
      notification.items.map { |item| item["kind"] }
    end

    # Spending that makes another row hold puts the month or its category off
    # pace too; a test about that row reads only the others.
    def other_than_pace(notification)
      kinds(notification) - %w[off_pace categories_off_pace]
    end

    def item(notification, kind)
      notification.items.find { |item| item["kind"] == kind }
    end

    def line(notification, kind)
      DailyNotification::ROWS.find { |row| row.kind == kind }.line(item(notification, kind))
    end

    def assert_waiting_for_words
      notification = assert_checked
      assert notification.told?
      assert_not notification.delivered?, "expected it to wait for the assistant's words"
      assert_empty notification.push_deliveries
      notification
    end

    def word_it(notification)
      perform_enqueued_jobs(only: Ai::GenerationJob)
      notification.reload
      assert notification.delivered?
      assert_equal [ @subscription.id ], notification.push_deliveries.map(&:subscription_id)
      notification
    end

    def dining_behind_pace
      dining = @family.categories.create!(name: "Dining", color: "#404040", lucide_icon: "circle")
      groceries = @family.categories.create!(name: "Groceries test", color: "#202020", lucide_icon: "circle")
      budget_with(dining => 100, groceries => 1000)
      create_transaction(account: @checking, category: dining, amount: 80, date: Date.current - 1)
    end

    def budget_with(lines)
      start = Date.current.beginning_of_month
      budget = @family.budgets.create!(start_date: start, end_date: start.end_of_month,
        budgeted_spending: lines.values.sum, expected_income: 10_000, currency: "USD")
      lines.each do |category, amount|
        budget.budget_categories.create!(category: category, budgeted_spending: amount, currency: "USD")
      end
      budget
    end

    # 300 spent on Monday against a 400 month: a week's share is about 93,
    # so this week is about 207 behind, 3 weeks.
    def slow_down_month
      budget_with(@category => 400)
      create_transaction(account: @checking, category: @category, amount: 300, date: Date.current - 1)
    end

    # Last month's budget, with nothing spent: every week's share is surplus.
    def surplus_last_month(amount)
      start = Date.current.beginning_of_month.prev_month
      budget = @family.budgets.create!(start_date: start, end_date: start.end_of_month,
        budgeted_spending: amount, expected_income: 10_000, currency: "USD")
      budget.budget_categories.create!(category: @category, budgeted_spending: amount, currency: "USD")
      budget
    end

    def bill(name, amount, due)
      series = @family.recurring_transactions.create!(
        name: name, account: @checking, amount: amount, currency: "USD",
        expected_day_of_month: due.day, last_occurrence_date: due << 1, next_expected_date: due,
        status: "active", manual: true
      )
      series.recurring_occurrences.delete_all
      series.recurring_occurrences.create!(family: @family, original_due_on: due, due_on: due, currency: "USD")
    end

    def statements_ready_from(day)
      @family.update!(statement_day: day)
      @checking.update!(monthly_statement: true)
    end

    def history(first, hour, opened:)
      opened.each_with_index do |was_opened, index|
        @user.daily_notifications.create!(
          sent_on: first + (index * 2).weeks, send_hour: hour, time_zone: ZONE,
          items: [ { "kind" => "payment_due", "bills" => [], "path" => "/bills" } ],
          opened_at: (Time.current if was_opened)
        )
      end
    end
end
