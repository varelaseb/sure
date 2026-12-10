# frozen_string_literal: true

json.data do
  json.partial! "api/v1/financial_tasks/run", run: @run
end
