module PagesHelper
  # Home's data line when every source is fresh: "Updated 2h ago", in the
  # largest whole unit, a minute at least.
  def fresh_updated_line(time)
    seconds = [ Time.current - time, 60 ].max
    unit, count = if seconds < 1.hour
      [ "minutes", seconds / 1.minute ]
    elsif seconds < 1.day
      [ "hours", seconds / 1.hour ]
    else
      [ "days", seconds / 1.day ]
    end

    t("pages.dashboard.fresh.updated_#{unit}", count: count.floor)
  end
end
