module CashForecastsHelper
  def cash_forecast_chart_data(forecast)
    forecast.months.map do |month|
      status = cash_forecast_month_status(month)
      milestones = forecast.milestones.in(month.starts_on)
      {
        index: month.index,
        label: l(month.starts_on, format: "%B %Y"),
        short_label: l(month.starts_on, format: "%b"),
        in: month.money_in.amount.to_f,
        out: month.money_out.amount.to_f,
        end: month.cash_at_end.amount.to_f,
        status: status,
        status_text: status && t("cash_forecasts.months.#{status}"),
        in_text: format_money(month.money_in),
        out_text: format_money(month.money_out),
        end_text: format_money(month.cash_at_end),
        milestone: milestones.map { |milestone| milestone.goal.name }.to_sentence.presence,
        milestone_text: milestones.map { |milestone| cash_forecast_milestone_label(milestone) }.to_sentence.presence
      }
    end
  end

  def cash_forecast_milestone_label(milestone)
    t(milestone.paid_off? ? "cash_forecasts.milestones.paid_off" : "cash_forecasts.milestones.reached", name: milestone.goal.name)
  end

  def cash_forecast_month_status(month)
    if month.out_of_credit?
      "out_of_credit"
    elsif month.short?
      "short"
    end
  end

  def cash_forecast_month_row_class(month)
    if month.out_of_credit?
      "bg-destructive/10"
    elsif month.short?
      "bg-warning/10"
    end
  end

  def cash_forecast_month_pill(month)
    if month.out_of_credit?
      render DS::Pill.new(label: t("cash_forecasts.months.out_of_credit"), tone: :destructive, style: :filled, marker: false, icon: "circle-alert")
    elsif month.short?
      render DS::Pill.new(label: t("cash_forecasts.months.short"), tone: :warning, marker: false)
    end
  end
end
