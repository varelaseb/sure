# frozen_string_literal: true

require "test_helper"
require Rails.root.join("test/support/financial_tasks_test_helper").to_s

class Api::V1::FinancialTasksControllerTest < ActionDispatch::IntegrationTest
  include FinancialTasksTestHelper

  setup do
    @admin = users(:family_admin)
    @member = users(:family_member)
    @family = @admin.family
    @kind = financial_task_kinds(:pay_card)

    @admin.api_keys.active.destroy_all
    @member.api_keys.active.destroy_all

    @api_key = create_api_key(@admin, "read_write")
    @read_only_api_key = create_api_key(@admin, "read")
    @member_api_key = create_api_key(@member, "read_write")
  end

  teardown do
    redis = Redis.new
    [ @api_key, @read_only_api_key, @member_api_key ].each { |key| redis.del("api_rate_limit:#{key.id}") }
    redis.close
  end

  test "needs a key and a family admin" do
    get api_v1_financial_tasks_runs_to_relay_url
    assert_response :unauthorized

    get api_v1_financial_tasks_runs_to_relay_url, headers: api_headers(@member_api_key)
    assert_response :forbidden

    get api_v1_financial_tasks_coming_due_url, headers: api_headers(@member_api_key)
    assert_response :forbidden
  end

  test "taking and reporting a run need the write scope" do
    run = @kind.start_run!

    post api_v1_financial_tasks_take_run_url(run), headers: api_headers(@read_only_api_key)
    assert_response :forbidden

    post api_v1_financial_tasks_report_run_url(run), params: { outcome: "unreachable" }, headers: api_headers(@read_only_api_key)
    assert_response :forbidden
    assert run.reload.with_aside?
  end

  test "runs to relay hold everything a bill's job needs" do
    occurrence = create_due_bill(family: @family, name: "Bancolombia Visa", amount: 300, due_in: 3, kind: @kind, currency: "COP")
    run = @kind.start_run!(occurrence: occurrence)

    get api_v1_financial_tasks_runs_to_relay_url, headers: api_headers(@read_only_api_key)

    assert_response :success
    data = JSON.parse(response.body)["data"]
    assert_equal [ run.id ], data.map { |row| row["id"] }
    row = data.first
    assert_equal "with_aside", row["state"]
    assert_equal({ "id" => @kind.id, "name" => "Pay Bancolombia card" }, row["kind"])
    assert_equal false, row["first_run"], "the kind's fixture run is done, so it has a script"
    assert_equal(
      { "id" => occurrence.recurring_transaction_id, "occurrence_id" => occurrence.id, "payee" => "Bancolombia Visa",
        "amount" => "300.0", "currency" => "COP", "due_on" => (Date.current + 3).iso8601,
        "account" => { "id" => accounts(:depository).id, "name" => accounts(:depository).name } },
      row["bill"]
    )
  end

  test "a kind with no done run is a first run, and a run for the kind alone names no bill" do
    kind = financial_task_kinds(:fetch_statement)
    run = kind.start_run!

    get api_v1_financial_tasks_runs_to_relay_url, headers: api_headers(@api_key)

    row = JSON.parse(response.body)["data"].find { |r| r["id"] == run.id }
    assert_equal true, row["first_run"]
    assert_nil row["bill"]
  end

  test "taking a run sends it once" do
    run = @kind.start_run!

    post api_v1_financial_tasks_take_run_url(run), headers: api_headers(@api_key)
    assert_response :success
    assert_equal run.id, JSON.parse(response.body)["data"]["id"]
    assert run.reload.taken_at.present?

    get api_v1_financial_tasks_runs_to_relay_url, headers: api_headers(@api_key)
    assert_empty JSON.parse(response.body)["data"]

    post api_v1_financial_tasks_take_run_url(run), headers: api_headers(@api_key)
    assert_response :conflict
  end

  test "a finished run is not relayed and cannot be taken" do
    run = financial_task_runs(:paid)

    post api_v1_financial_tasks_take_run_url(run), headers: api_headers(@api_key)

    assert_response :conflict
  end

  test "a run of another family is not found" do
    run = @kind.start_run!
    run.update_column(:family_id, families(:empty).id)

    post api_v1_financial_tasks_take_run_url(run), headers: api_headers(@api_key)

    assert_response :not_found
  end

  test "a done report shows on the run as the page reads it" do
    run = @kind.start_run!
    approved_at = Time.zone.parse("2026-12-09 19:38")

    post api_v1_financial_tasks_report_run_url(run), headers: api_headers(@api_key), as: :json, params: {
      outcome: "done",
      report: {
        summary: "Paid COP 1.756.900 from Bancolombia Ahorros.",
        steps: [
          { kind: "step", text: "Signed in" },
          { kind: "wait", text: "the Clave Dinámica", minutes: 3 },
          { kind: "payment", amount: "1756900", currency: "COP", payee: "Bancolombia Visa", account: "Bancolombia Ahorros",
            approved_at: approved_at.iso8601, decision: "aside-decision-7" }
        ],
        script_change: "the Pay card button moved under Pagos.",
        aside_url: "https://aside.example.com/tasks/7"
      }
    }

    assert_response :success
    assert_equal "done", JSON.parse(response.body)["data"]["state"]
    run.reload
    assert run.done?
    report = run.report
    assert_equal "Paid COP 1.756.900 from Bancolombia Ahorros.", report.summary
    assert_equal %w[step wait payment], report.steps.map(&:kind)
    assert_equal 3, report.steps.second.minutes
    payment = report.steps.third
    assert_equal Money.new(1_756_900, "COP"), payment.amount
    assert_equal [ "Bancolombia Visa", "Bancolombia Ahorros", "aside-decision-7" ], [ payment.payee, payment.account, payment.decision ]
    assert_equal approved_at, payment.approved_at
    assert_equal "the Pay card button moved under Pagos.", report.script_change
    assert_equal "https://aside.example.com/tasks/7", report.aside_url
  end

  test "a stopped report names its step and need" do
    run = @kind.start_run!

    post api_v1_financial_tasks_report_run_url(run), headers: api_headers(@api_key), as: :json,
         params: { outcome: "stopped", report: { stopped_at: "sign-in", need: "Turn the VPN on." } }

    assert_response :success
    run.reload
    assert run.stopped?
    assert_equal [ "sign-in", "Turn the VPN on." ], [ run.report.stopped_at, run.report.need ]
  end

  test "an unreachable run ends stopped because Aside could not be reached" do
    run = @kind.start_run!

    post api_v1_financial_tasks_report_run_url(run), params: { outcome: "unreachable" }, headers: api_headers(@api_key)

    assert_response :success
    run.reload
    assert run.stopped?
    assert run.report.unreachable?
  end

  test "a report needs a known outcome and a run still with Aside" do
    run = @kind.start_run!

    post api_v1_financial_tasks_report_run_url(run), params: { outcome: "with_aside" }, headers: api_headers(@api_key)
    assert_response :unprocessable_entity
    assert run.reload.with_aside?

    post api_v1_financial_tasks_report_run_url(financial_task_runs(:paid)), params: { outcome: "stopped" }, headers: api_headers(@api_key)
    assert_response :conflict
    assert financial_task_runs(:paid).reload.done?
  end

  test "coming due lists bills to pay by hand and whether a run was started" do
    started = create_due_bill(family: @family, name: "Bancolombia Visa", amount: 300, due_in: 2, kind: @kind)
    waiting = create_due_bill(family: @family, name: "CRA instalment", amount: 1250, due_in: 3, kind: financial_task_kinds(:fetch_statement))
    create_due_bill(family: @family, name: "Autopay card", amount: 50, due_in: 1, kind: @kind).recurring_transaction.update_column(:autopay, true)
    @kind.start_run!(occurrence: started)

    get api_v1_financial_tasks_coming_due_url, headers: api_headers(@read_only_api_key)

    assert_response :success
    assert_equal(
      [ { "occurrence_id" => started.id, "bill" => { "id" => started.recurring_transaction_id, "name" => "Bancolombia Visa" },
          "amount" => "300.0", "currency" => "USD", "due_on" => (Date.current + 2).iso8601,
          "kind" => { "id" => @kind.id, "name" => "Pay Bancolombia card" }, "run_started" => true },
        { "occurrence_id" => waiting.id, "bill" => { "id" => waiting.recurring_transaction_id, "name" => "CRA instalment" },
          "amount" => "1250.0", "currency" => "USD", "due_on" => (Date.current + 3).iso8601,
          "kind" => { "id" => financial_task_kinds(:fetch_statement).id, "name" => "Fetch BMO statement" }, "run_started" => false } ],
      JSON.parse(response.body)["data"]
    )
  end

  private

    def create_api_key(user, scope)
      ApiKey.create!(
        user: user,
        name: "Test #{scope} key",
        scopes: [ scope ],
        display_key: "test_#{scope}_#{SecureRandom.hex(8)}",
        source: scope == "read" ? "mobile" : "web"
      )
    end
end
