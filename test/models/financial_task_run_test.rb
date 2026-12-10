require "test_helper"

class FinancialTaskRunTest < ActiveSupport::TestCase
  setup do
    @run = financial_task_kinds(:fetch_statement).start_run!
  end

  test "Aside's done report ends the run with its summary, steps, script change and link" do
    @run.record_report!(outcome: "done", attributes: {
      summary: "November statement downloaded.",
      steps: [
        { kind: "step", text: "Signed in" },
        { kind: "wait", text: "your code", minutes: 2 },
        { kind: "payment", amount: "12.50", currency: "USD", payee: "BMO", account: "Chequing",
          approved_at: "2026-12-01T10:00:00Z", decision: "d-1" },
        { kind: "nonsense", text: "dropped" }
      ],
      script_change: "The download link moved.",
      aside_url: "https://aside.example.com/tasks/9"
    })

    report = @run.reload.report
    assert @run.done?
    assert @run.finished_at
    assert_equal "November statement downloaded.", report.summary
    assert_equal %w[step wait payment], report.steps.map(&:kind)
    assert_equal 2, report.steps.second.minutes
    payment = report.steps.third
    assert_equal Money.new(BigDecimal("12.50"), "USD"), payment.amount
    assert payment.signed?
    assert_equal "The download link moved.", report.script_change
    assert_equal "https://aside.example.com/tasks/9", report.aside_url
  end

  test "a stopped report names the step and what Aside needs" do
    @run.record_report!(outcome: "stopped", attributes: { "stopped_at" => "sign-in", "need" => "Turn the VPN on." })

    assert @run.reload.stopped?
    assert_equal "sign-in", @run.report.stopped_at
    assert_equal "Turn the VPN on.", @run.report.need
  end

  test "the relay giving up stops the run as unreachable" do
    @run.unreachable!

    assert @run.reload.stopped?
    assert @run.report.unreachable?
  end

  test "a run reports once" do
    @run.unreachable!

    assert_raises(ActiveRecord::RecordInvalid) { @run.record_report!(outcome: "done", attributes: {}) }
    assert_raises(ArgumentError) { financial_task_kinds(:pay_card).start_run!.record_report!(outcome: "with_aside", attributes: {}) }
  end

  test "a report links to Aside only over http" do
    report = FinancialTaskRun::Report.new("aside_url" => "javascript:alert(1)")

    assert_nil report.aside_url
    assert_not report.details?
  end
end
