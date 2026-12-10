# frozen_string_literal: true

json.data @runs do |run|
  json.partial! "api/v1/financial_tasks/run", run: run
end
