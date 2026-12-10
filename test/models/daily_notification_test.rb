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

  test "a purchase that takes a category way over its budget is told by name, with no amount" do
    at(TUESDAY, 11) do
      budget = budget_with(@category => 100)
      create_transaction(account: @checking, category: @category, amount: 140, date: Date.current)
      assert_empty other_than_pace(send_due), "just under one and a half times its budget"

      create_transaction(account: @checking, category: @category, amount: 15, date: Date.current)
      notification = sole_sent(send_due, "way_over")
      payload = notification.payload
      assert_equal "Way over budget: Dining out", payload[:title]
      assert_equal "/budgets/#{Budget.date_to_param(budget.start_date)}", payload[:data][:path]
      assert_no_match(/155|100|\$/, payload.values_at(:title, :body).join(" "))
    end
  end

  test "way over is told once a month for each category" do
    other = @family.categories.create!(name: "Travel test", color: "#303030", lucide_icon: "circle")
    at(TUESDAY, 11) do
      budget_with(@category => 100, other => 100)
      create_transaction(account: @checking, category: @category, amount: 150, date: Date.current)
      assert_equal [ "way_over" ], other_than_pace(send_due)
      assert_empty other_than_pace(send_due)

      create_transaction(account: @checking, category: other, amount: 150, date: Date.current)
      assert_equal "Way over budget: Travel test", sole_sent(send_due, "way_over").payload[:title]
    end
    at(TUESDAY + 1, 11) { assert_empty other_than_pace(send_due) }
  end

  test "a bill due tomorrow is told at 8 am by name, in Sure's words, with the account short for it" do
    at(TUESDAY, 8) do
      create_transaction(account: @checking, amount: 10, date: Date.current - 1)
      @checking.update_columns(balance: 100)
      bill("Rent", 1460, Date.current + 1)

      notification = sole_sent(send_due, "payment_due")
      assert_equal "Payment due tomorrow: Rent. #{@checking.name} is short for Rent", notification.payload[:title]
      assert_equal "/bills", notification.payload[:data][:path]
      assert_empty send_due, "once that morning"
    end
  end

  test "a bill the account covers is told without a shortfall" do
    at(TUESDAY, 8) do
      create_transaction(account: @checking, amount: 10, date: Date.current - 1)
      @checking.update_columns(balance: 5000)
      bill("Rent", 1460, Date.current + 1)

      assert_equal "Payment due tomorrow: Rent", sole_sent(send_due, "payment_due").payload[:title]
    end
  end

  test "a bill due tomorrow is told only in the morning" do
    at(TUESDAY, 9) do
      bill("Rent", 15, Date.current + 1)
      assert_empty send_due
    end
  end

  test "a statement ready to upload is told each morning by account, with no amount, and opens Statements" do
    statements_ready_from(5)

    at(TUESDAY, 8) do
      payload = sole_sent(send_due, "statements_to_upload").payload
      assert_equal "Statements ready to upload: #{@checking.name}", payload[:title]
      assert_equal "/account_statements", payload[:data][:path]
      assert_no_match(/\d/, payload[:title])
    end
    at(TUESDAY, 11) { assert_empty send_due }
    at(TUESDAY + 1, 8) do
      assert_equal "Statements ready to upload: #{@checking.name}", sole_sent(send_due, "statements_to_upload").payload[:title]
    end
  end

  test "nothing is told of a statement before the statement day" do
    statements_ready_from(TUESDAY.day + 1)

    at(TUESDAY, 8) { assert_empty send_due }
  end

  test "a statement is no longer told once it is in" do
    statements_ready_from(5)
    at(TUESDAY, 8) { sole_sent(send_due, "statements_to_upload") }

    october = TUESDAY.prev_month.beginning_of_month
    statement = AccountStatement.create_from_upload!(
      family: @family, account: @checking,
      file: uploaded_file(filename: "statement.csv", content_type: "text/csv",
                          content: "date,amount\n#{october},1\n#{october.end_of_month},2\n")
    )
    statement.update!(period_start_on: october, period_end_on: october.end_of_month)

    at(TUESDAY + 1, 8) { assert_empty send_due }
  end

  test "a goal that turns Behind is told once, and again only after it was back on track" do
    goal = goals(:vacation_italy)
    goal.update_columns(state: "active")

    Goal.any_instance.stubs(:behind_pace?).returns(true)
    at(TUESDAY, 11) do
      notification = sole_sent(send_due, "behind_on_savings")
      assert_equal "Behind on savings: #{goal.name}", notification.payload[:title]
      assert_equal "/goals/#{goal.id}", notification.payload[:data][:path]
    end
    at(TUESDAY + 1, 11) { assert_empty send_due }

    Goal.any_instance.stubs(:behind_pace?).returns(false)
    at(TUESDAY + 2, 11) { assert_empty send_due }

    Goal.any_instance.stubs(:behind_pace?).returns(true)
    at(TUESDAY + 3, 11) { sole_sent(send_due, "behind_on_savings") }
  end

  test "Monday at 8 am recaps how many categories are over and under, naming the ones over" do
    groceries = @family.categories.create!(name: "Groceries test", color: "#202020", lucide_icon: "circle")
    travel = @family.categories.create!(name: "Travel test", color: "#303030", lucide_icon: "circle")
    monday = TUESDAY - 1

    at(monday, 8) do
      budget_with(@category => 100, groceries => 100, travel => 100)
      create_transaction(account: @checking, category: @category, amount: 120, date: Date.current)
      create_transaction(account: @checking, category: groceries, amount: 20, date: Date.current)

      notification = sole_sent(send_due, "weekly_recap")
      assert_equal "Weekly recap: 1 over budget, 2 under. Over: Dining out", notification.payload[:title]
      assert_equal "/budgets/#{Budget.date_to_param(Date.current)}", notification.payload[:data][:path]
    end
  end

  test "a recap with no category over says so" do
    assert_equal "Weekly recap: 0 over budget, 3 under",
      DailyNotification::WeeklyRecap.describe("over" => 0, "under" => 3, "names" => [])
  end

  test "no recap on other days" do
    at(TUESDAY, 8) do
      budget_with(@category => 100)
      create_transaction(account: @checking, category: @category, amount: 120, date: Date.current)

      assert_empty other_than_pace(send_due)
    end
  end

  test "a bill due at 8 am and a category way over later that day go as two notifications" do
    at(TUESDAY, 8) do
      budget_with(@category => 100)
      create_transaction(account: @checking, category: @category, amount: 140, date: Date.current)
      bill("Rent", 15, Date.current + 1)
      assert_equal [ "payment_due" ], other_than_pace(send_due)
    end
    at(TUESDAY, 11) do
      create_transaction(account: @checking, category: @category, amount: 15, date: Date.current)
      assert_equal [ "way_over" ], other_than_pace(send_due)
    end

    sent = @user.daily_notifications.where(kind: %w[payment_due way_over]).order(:created_at)
    assert_equal [ "Payment due tomorrow: Rent", "Way over budget: Dining out" ], sent.map { |notification| notification.payload[:title] }
    assert_equal 2, sent.map { |notification| notification.payload[:tag] }.uniq.size, "each shows on its own"
  end

  test "a purchase at 3 am that takes a category way over is held, and goes at 8 am though it was refunded since" do
    purchase = nil
    at(TUESDAY, 3) do
      budget_with(@category => 100)
      purchase = create_transaction(account: @checking, category: @category, amount: 150, date: Date.current)
      held(sole_written(send_due, "way_over"))
    end
    at(TUESDAY, 7, 45) do
      purchase.destroy!
      assert_empty other_than_pace(send_due)
      held(@user.daily_notifications.find_by!(kind: "way_over"))
    end
    at(TUESDAY, 8) do
      assert_empty other_than_pace(send_due), "written at 3 am, not again"
      notification = delivered(@user.daily_notifications.find_by!(kind: "way_over"))
      assert_equal Time.current, notification.delivered_at
    end
  end

  test "a trigger from 10 pm is held until 8 am the next day" do
    at(TUESDAY, 21, 45) do
      budget_with(@category => 100)
      assert_empty send_due
      create_transaction(account: @checking, category: @category, amount: 150, date: TUESDAY)
    end
    at(TUESDAY, 22) { held(sole_written(send_due, "way_over")) }
    at(TUESDAY + 1, 7, 45) { held(@user.daily_notifications.find_by!(kind: "way_over")) }
    at(TUESDAY + 1, 8) do
      assert_empty other_than_pace(send_due)
      delivered(@user.daily_notifications.find_by!(kind: "way_over"))
    end
  end

  test "a move off pace at night is told at 8 am though the month moved on to a better off verdict since" do
    budget = rest = nil
    at(TUESDAY, 6) do
      budget = budget_with(@category => 400)
      RecordPaceVerdictsJob.perform_now
      assert_not_includes send_due.map(&:kind), "off_pace", "on pace"
    end
    at(TUESDAY, 6, 5) do
      spend(130)
      rest = spend(170)
      RecordPaceVerdictsJob.perform_now
    end
    at(TUESDAY, 6, 15) { assert_equal "slow_down", held(sole_written(send_due, "off_pace")).item["verdict"] }
    at(TUESDAY, 7, 5) do
      rest.destroy!
      RecordPaceVerdictsJob.perform_now
    end
    at(TUESDAY, 7, 15) { assert_not_includes send_due.map(&:kind), "off_pace", "Ease off is better than Slow down" }
    at(TUESDAY, 8) do
      send_due
      assert_equal "slow_down", delivered(@user.daily_notifications.find_by!(kind: "off_pace")).item["verdict"]
    end
    assert_equal %w[on_pace slow_down ease_off], budget.pace_verdicts.for_month.order(:created_at).pluck(:verdict)
  end

  test "a category that catches up and falls behind again at night is told again at 8 am" do
    groceries = @family.categories.create!(name: "Groceries test", color: "#202020", lucide_icon: "circle")
    purchase = nil
    at(TUESDAY, 11) do
      budget_with(@category => 100, groceries => 1000)
      purchase = spend(80)
      sole_sent(send_due, "category_off_pace")
    end
    at(TUESDAY, 22, 30) do
      purchase.destroy!
      assert_not_includes send_due.map(&:kind), "category_off_pace", "caught up"
    end
    at(TUESDAY, 23, 30) do
      spend(80, date: TUESDAY - 1)
      held(sole_written(send_due, "category_off_pace"))
    end
    at(TUESDAY + 1, 8) do
      send_due
      told = @user.daily_notifications.where(kind: "category_off_pace").order(:created_at)
      assert_equal 2, told.size
      told.each { |notification| delivered(notification) }
    end
  end

  test "morning and night follow the phone's time zone" do
    @subscription.session.remember_time_zone!("Asia/Tokyo")
    travel_to Time.find_zone("Asia/Tokyo").local(2026, 11, 17, 8) do
      bill("Rent", 15, Date.new(2026, 11, 18))

      notification = sole_sent(send_due, "payment_due")
      assert_equal "Asia/Tokyo", notification.time_zone
      assert_equal Date.new(2026, 11, 17), notification.sent_on
    end
  end

  test "with nothing to tell, a purchase and an income send nothing" do
    at(TUESDAY, 11) do
      assert_no_enqueued_jobs only: DeliverInsightNotificationJob do
        create_transaction(account: @checking, amount: 40, date: Date.current)
        create_transaction(account: @checking, amount: -900, date: Date.current)
        assert_empty send_due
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

  test "a purchase that moves the month to Slow down is told with how many weeks behind, with no amount, opening Home" do
    at(TUESDAY, 11) do
      budget_with(@category => 400)
      assert_empty send_due, "on pace"

      spend(300)
      notification = sole_sent(send_due, "off_pace")
      assert_equal "slow_down", notification.item["verdict"]
      assert_equal 3, notification.item["weeks_behind"]
      assert notification.item["behind"].to_d.positive?, "the record keeps how far behind"
      assert_equal "Off pace: Slow down, 3 weeks behind", notification.payload[:title]
      assert_equal "/", notification.payload[:data][:path]
      assert_no_match(/\$|\d{2,}/, notification.payload.slice(:title, :body).to_json)
    end
  end

  test "Off pace is told again for a worse verdict, and for a move off once the month was back on pace" do
    budget = nil
    first = over = nil
    at(TUESDAY, 11) do
      budget = budget_with(@category => 400)
      first = spend(300)
      assert_includes send_due.map(&:kind), "off_pace"
    end
    at(TUESDAY, 11, 15) do
      spend(10)
      assert_not_includes send_due.map(&:kind), "off_pace", "still Slow down"
    end
    at(TUESDAY, 11, 30) do
      over = spend(100)
      assert_equal "over_budget", sole_sent(send_due, "off_pace").item["verdict"]
    end
    at(TUESDAY, 11, 45) do
      [ first, over ].each(&:destroy!)
      assert_not_includes send_due.map(&:kind), "off_pace", "back on pace"
    end
    at(TUESDAY, 12) do
      spend(300)
      assert_equal "slow_down", sole_sent(send_due, "off_pace").item["verdict"]
    end
    assert_equal %w[slow_down over_budget on_pace slow_down], budget.pace_verdicts.for_month.order(:created_at).pluck(:verdict)
  end

  test "Slow down, then Ease off, then Slow down again tells Slow down twice and Ease off never" do
    budget = rest = nil
    at(TUESDAY, 10, 45) do
      budget = budget_with(@category => 400)
      assert_empty send_due, "on pace"
    end
    at(TUESDAY, 11) do
      spend(130)
      rest = spend(170)
      assert_equal "slow_down", sole_sent(send_due, "off_pace").item["verdict"]
    end
    at(TUESDAY, 11, 15) do
      rest.destroy!
      assert_not_includes send_due.map(&:kind), "off_pace", "Ease off is better than Slow down"
      assert_equal "ease_off", budget.pace_verdicts.for_month.order(:created_at).last.verdict
    end
    at(TUESDAY, 11, 30) do
      spend(170)
      assert_equal "slow_down", sole_sent(send_due, "off_pace").item["verdict"]
    end
    assert_equal %w[slow_down slow_down], @user.daily_notifications.where(kind: "off_pace").order(:created_at).map { |told| told.item["verdict"] }
  end

  test "a category falling behind its own pace is told by name while the month is on pace, and again only once it caught up" do
    groceries = @family.categories.create!(name: "Groceries test", color: "#202020", lucide_icon: "circle")
    at(TUESDAY, 11) do
      budget = budget_with(@category => 100, groceries => 1000)
      assert_empty send_due

      purchase = spend(80, date: Date.current - 1)
      notification = sole_sent(send_due, "category_off_pace")
      category = notification.item["categories"].sole
      assert_equal [ "Dining out", "slow_down" ], category.values_at("name", "verdict")
      assert category["weeks_behind"].positive?
      assert_equal "Off pace: Dining out", notification.payload[:title]
      assert_equal "/budgets/#{Budget.date_to_param(budget.start_date)}", notification.payload[:data][:path]
      assert_empty send_due, "still behind"

      purchase.destroy!
      assert_empty send_due, "caught up"

      spend(80, date: Date.current - 1)
      sole_sent(send_due, "category_off_pace")
    end
  end

  test "a category whose bills fill its budget, with nothing else spent, is not told off pace" do
    rent = @family.categories.create!(name: "Rent test", color: "#505050", lucide_icon: "circle")
    at(TUESDAY, 11) do
      budget_with(rent => 1460)
      series = @family.recurring_transactions.create!(
        name: "Rent", account: @checking, amount: 1460, currency: "USD", bill_type: "bill", category_id: rent.id,
        expected_day_of_month: 25, last_occurrence_date: TUESDAY.change(day: 25) << 1, next_expected_date: TUESDAY.change(day: 25),
        status: "active", manual: true
      )
      series.recurring_occurrences.delete_all
      series.recurring_occurrences.create!(family: @family, original_due_on: TUESDAY.change(day: 25),
        due_on: TUESDAY.change(day: 25), currency: "USD", expected_amount: 1460)

      assert_equal [], DailyNotification::CategoryOffPace.new(user: @user, today: Date.current).items
    end
  end

  test "Extra money names the first goal, with no amount, and opens a filled transfer to its account" do
    goal = goals(:vacation_italy)
    at(TUESDAY, 11) do
      surplus_last_month(400)
      goal.update_columns(state: "active")
      assert_empty send_due, "before this month's first income"

      create_transaction(account: @checking, amount: -2000, date: Date.current - 1, name: "Paycheque")
      notification = sole_sent(send_due, "extra_money")
      assert_equal "Extra money to put toward #{goal.name}", notification.payload[:title]
      assert_equal "400.0", notification.item["amount"]
      assert_equal Rails.application.routes.url_helpers.new_transfer_path(to_account_id: @checking.id, amount: "400.0"), notification.payload[:data][:path]
      assert_no_match(/400/, notification.payload.slice(:title, :body).to_json)
    end
    at(TUESDAY + 1, 11) { assert_empty send_due, "once a month" }
  end

  test "Extra money opens the goal when it has no account it is paid into" do
    goal = goals(:vacation_italy)
    goal.goal_accounts.delete_all
    goal.update_columns(state: "active")
    at(TUESDAY, 11) do
      surplus_last_month(400)
      create_transaction(account: @checking, amount: -2000, date: Date.current - 1)

      assert_equal "/goals/#{goal.id}", sole_sent(send_due, "extra_money").payload[:data][:path]
    end
  end

  test "Extra money names the top goal in Goals' order and opens a transfer to its debt" do
    goals(:vacation_italy).update_columns(state: "active", position: 1)
    loan = @family.accounts.create!(name: "Car loan", currency: "USD", balance: 8_000, accountable: Loan.new(interest_rate: 6))
    debt_goal = @family.goals.create!(goal_type: "debt", debt_account: loan, target_date: TUESDAY.advance(months: 6))
    assert Goal::Order.new(@family).move_up(debt_goal)
    at(TUESDAY, 11) do
      surplus_last_month(400)
      create_transaction(account: @checking, amount: -2000, date: Date.current - 1)

      notification = sole_sent(send_due, "extra_money")
      assert_equal "Extra money to put toward #{debt_goal.name}", notification.payload[:title]
      assert_equal Rails.application.routes.url_helpers.new_transfer_path(to_account_id: loan.id, amount: "400.0"), notification.payload[:data][:path]
    end
  end

  test "the assistant words Category off pace from the Strategy, with Sure's names and no amount" do
    use_ai_routes
    Assistant::Memory.new(@user).update(strategy: "Eating out is the first thing to cut.")
    requests = stub_ai(:notification_advice, returns: {
      lines: [ { kind: "category_off_pace", text: "Dining is behind its pace: eat in this week, as you planned" } ]
    })

    at(TUESDAY, 11) do
      dining_behind_pace
      notification = word_it(waiting_for_words(send_due.sole))

      assert_equal "Dining is behind its pace: eat in this week, as you planned", notification.payload[:title]
      assert_includes requests.sole.input, "Eating out is the first thing to cut."
      assert_no_match(/80|100|\$/, requests.sole.input[/THE NOTIFICATION'S ROWS:.*?```\n\n/m])
    end
  end

  test "a notification worded at night goes in the assistant's words at 8 am" do
    use_ai_routes
    stub_ai(:notification_advice, returns: {
      lines: [ { kind: "category_off_pace", text: "Dining is behind its pace: eat in this week" } ]
    })
    notification = nil
    at(TUESDAY, 23) do
      dining_behind_pace
      notification = send_due.sole
      perform_enqueued_jobs(only: [ Ai::GenerationJob, DeliverDailyNotificationJob ])
      held(notification)
    end
    at(TUESDAY + 1, 8) do
      send_due
      assert_equal "Dining is behind its pace: eat in this week", delivered(notification).payload[:title]
    end
  end

  test "a notification still waiting for its words at 10 pm is held until 8 am" do
    use_ai_routes
    notification = nil
    at(TUESDAY, 21, 58) do
      dining_behind_pace
      notification = waiting_for_words(send_due.sole)
    end
    at(TUESDAY, 22, 3) do
      perform_enqueued_jobs(only: DeliverDailyNotificationJob)
      held(notification)
    end
    at(TUESDAY + 1, 8) do
      send_due
      delivered(notification)
    end
  end

  test "when the assistant does not answer in time, Off pace goes in Sure's plain words" do
    use_ai_routes
    at(TUESDAY, 11) do
      budget_with(@category => 400)
      send_due
      spend(300)
      notification = waiting_for_words(sole_sent_kind(send_due, "off_pace"))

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
    at(TUESDAY, 11) do
      slow_down_month
      notification = waiting_for_words(sole_sent_kind(send_due, "off_pace"))
      assert_equal "Off pace: Slow down, 3 weeks behind", word_it(notification).payload[:title]
    end
  end

  test "words that drop Sure's number, add one, or carry an amount keep Sure's plain words" do
    use_ai_routes
    stub_ai(:notification_advice, returns: {
      lines: [
        { kind: "off_pace", text: "Slow down, you are 2 weeks behind" },
        { kind: "category_off_pace", text: "Dining out is $207 behind" }
      ]
    })
    at(TUESDAY, 11) do
      slow_down_month
      sent = send_due.each { |notification| waiting_for_words(notification) }
      perform_enqueued_jobs(only: Ai::GenerationJob)

      titles = sent.map { |notification| notification.reload.payload[:title] }
      assert_equal [ "Off pace: Slow down, 3 weeks behind", "Off pace: Dining out" ], titles
    end
  end

  test "words that come after the notification went are not written over it" do
    use_ai_routes
    stub_ai(:notification_advice, returns: { lines: [ { kind: "off_pace", text: "Slow down: 3 weeks behind, eat in" } ] })
    at(TUESDAY, 11) do
      slow_down_month
      notification = waiting_for_words(sole_sent_kind(send_due, "off_pace"))
      notification.deliver!

      perform_enqueued_jobs(only: Ai::GenerationJob)
      assert_equal "Off pace: Slow down, 3 weeks behind", notification.reload.payload[:title]
    end
  end

  test "notifications Sure words itself go at once, with no wait for the assistant" do
    use_ai_routes
    at(TUESDAY, 8) do
      bill("Rent", 15, Date.current + 1)
      assert_no_enqueued_jobs(only: Ai::GenerationJob) { assert sole_sent(send_due, "payment_due").delivered? }
    end
  end

  private
    def at(date, hour, minute = 0, &block)
      travel_to(Time.find_zone(ZONE).local(date.year, date.month, date.day, hour, minute), &block)
    end

    def send_due
      DailyNotification.send_due!(@user, now: Time.current)
    end

    def sole_sent_kind(notifications, kind)
      notifications.find { |notification| notification.kind == kind }.tap { |found| assert found, "expected #{kind}" }
    end

    # The one notification of `kind` sent, delivered to the phone.
    def sole_sent(notifications, kind)
      notification = notifications.select { |notification| notification.kind == kind }.sole
      assert notification.delivered?
      assert_equal [ @subscription.id ], notification.push_deliveries.map(&:subscription_id)
      notification
    end

    def sole_written(notifications, kind)
      notifications.select { |notification| notification.kind == kind }.sole
    end

    # Written at night: kept, sent to no phone yet.
    def held(notification)
      notification.reload
      assert_not notification.delivered?, "expected it held for the morning"
      assert_empty notification.push_deliveries
      notification
    end

    def delivered(notification)
      notification.reload
      assert notification.delivered?
      assert_equal [ @subscription.id ], notification.push_deliveries.map(&:subscription_id)
      notification
    end

    # Spending that makes another notification fire puts the month or its
    # category off pace too; a test about that notification reads only the others.
    def other_than_pace(notifications)
      notifications.map(&:kind) - %w[off_pace category_off_pace]
    end

    def waiting_for_words(notification)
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

    def spend(amount, date: Date.current - 1)
      create_transaction(account: @checking, category: @category, amount: amount, date: date)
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
      spend(300)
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
      @checking.update!(statement_cadence: "monthly")
    end
end
