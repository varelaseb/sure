# frozen_string_literal: true

# The day of each month by which every bank has made last month's statement
# available (AccountStatement::ToUpload). Prototype storage: a dynamic Setting.
module Family::StatementDay
  DAYS = (1..31)

  def statement_day
    Setting[statement_day_key]&.to_i
  end

  def update_statement_day(day)
    day = day.to_s.strip.presence&.to_i
    return false if day && !DAYS.cover?(day)

    Setting[statement_day_key] = day
    true
  end

  private
    def statement_day_key
      "statement_day_#{id}"
    end
end
