module FinancialTasksHelper
  RUN_STATE_TONES = { "with_aside" => :info, "done" => :success, "stopped" => :error }.freeze

  # "today", else "Dec 8".
  def financial_task_day(date)
    date = date.to_date
    date == Date.current ? t("financial_tasks.formats.today") : l(date, format: t("financial_tasks.formats.day"))
  end

  # "today 10:42", else "Dec 8, 09:15", in the family's time zone.
  def financial_task_moment(time)
    time = time.in_time_zone
    clock = l(time, format: t("financial_tasks.formats.clock"))
    t("financial_tasks.formats.moment", day: financial_task_day(time), clock: clock)
  end

  def financial_task_run_pill(run)
    render DS::Pill.new(label: t("financial_tasks.states.#{run.state}"), tone: RUN_STATE_TONES.fetch(run.state), marker: false)
  end

  # Where the kind stands: when it last ran and how, or that it never has.
  def financial_task_kind_last_run(kind, hint: false)
    run = kind.last_finished_run
    return t(hint ? "financial_tasks.kind.never_run_hint" : "financial_tasks.kind.never_run") if run.nil?

    key = run.stopped? ? "financial_tasks.kind.last_run_stopped" : "financial_tasks.kind.last_run"
    t(key, day: financial_task_day(run.started_at))
  end

  # On a computer the kind's row also names the bills it pays and what a first
  # run is like; a phone keeps to when it last ran.
  def financial_task_kind_subline(kind)
    bill_names = kind.bills.filter_map(&:display_name).sort
    desktop = [
      (t("financial_tasks.kind.pays", bills: bill_names.to_sentence) if bill_names.any?),
      financial_task_kind_last_run(kind, hint: true)
    ].compact.join(" · ")

    safe_join([
      tag.span(financial_task_kind_last_run(kind), class: "lg:hidden"),
      tag.span(desktop, class: "hidden lg:inline")
    ])
  end

  # The bill a run paid, if any, and when it started: with Aside since that
  # minute, else just the minute.
  def financial_task_run_facts(run)
    moment = financial_task_moment(run.started_at)
    moment = t("financial_tasks.run.started", moment: moment) if run.with_aside?
    [ run.recurring_transaction&.display_name, moment ].compact.join(" · ")
  end

  # The run's note under its facts: the summary, why it stopped, or nothing
  # while it is with Aside.
  def financial_task_run_note(run)
    report = run.report
    if run.stopped?
      return t("financial_tasks.run.unreachable") if report.unreachable?
      return t("financial_tasks.run.stopped_at", step: report.stopped_at, need: report.need) if report.stopped_at && report.need
    end

    report.summary || report.need
  end

  def financial_task_step_text(step)
    if step.wait?
      duration = step.minutes ? t("datetime.distance_in_words.x_minutes", count: step.minutes) : nil
      return duration ? t("financial_tasks.run.wait", what: step.text, duration: duration) : t("financial_tasks.run.wait_untimed", what: step.text)
    end
    return step.text unless step.payment?

    approval = t(
      "financial_tasks.run.payment",
      amount: step.amount&.format,
      payee: step.payee,
      account: step.account,
      time: step.approved_at ? l(step.approved_at.in_time_zone, format: t("financial_tasks.formats.clock")) : "-"
    )
    step.signed? ? t("financial_tasks.run.payment_signed", approval: approval) : approval
  end
end
