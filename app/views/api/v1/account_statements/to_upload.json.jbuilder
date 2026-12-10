# frozen_string_literal: true

json.data @rows do |row|
  json.account do
    json.id row.account.id
    json.name row.account.name
    json.currency row.account.currency
  end
  json.month row.month.strftime("%Y-%m")
  json.period_start row.period.begin.iso8601
  json.period_end row.period.end.iso8601
  json.ready_on row.ready_on.iso8601
end
