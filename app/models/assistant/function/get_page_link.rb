# The address of a page of Sure, for an answer to link (Assistant::PageLink).
class Assistant::Function::GetPageLink < Assistant::Function
  include Assistant::Function::MonthResolvable

  self.changes_data = false

  class << self
    def name
      "get_page_link"
    end

    def description
      <<~INSTRUCTIONS
        Get the address of a page of Sure, to link in your answer as a markdown
        link. Use it when the user asks to see or go to a page, and when your
        answer is about what a page shows. Transactions opens on a month or a
        date range when given one.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[page],
      properties: {
        page: { type: "string", enum: Assistant::PageLink.page_names(user) },
        month: { type: "string", description: "Transactions only: YYYY-MM, the month to show." },
        start_date: { type: "string", description: "Transactions only: YYYY-MM-DD, the first day to show." },
        end_date: { type: "string", description: "Transactions only: YYYY-MM-DD, the last day to show." }
      }
    )
  end

  def progress_label(params = {})
    page = progress_param(params, "page").to_s
    name = I18n.t("layouts.application.nav.#{page}", default: nil) if Assistant::PageLink::PAGES.key?(page)
    name ? progress_t(:progress_named, name:) : progress_t
  end

  def call(params = {})
    page = params["page"].to_s
    unless Assistant::PageLink.page_names(user).include?(page)
      return { error: "page must be one of #{Assistant::PageLink.page_names(user).join(', ')}" }
    end

    dates = date_range(params)
    if dates.present? && page != "transactions"
      return { error: "Only transactions takes a month or dates." }
    end

    query = dates.present? ? { q: dates.transform_values(&:iso8601) } : {}
    { page: page, url: Assistant::PageLink.page(page, **query) }.merge(dates.transform_values(&:iso8601))
  rescue Assistant::Error, Date::Error => e
    { error: e.message }
  end

  private
    def date_range(params)
      if params["month"].present?
        start_date = resolve_month_start(params["month"].to_s)
        { start_date: start_date, end_date: start_date.next_month - 1 }
      else
        {
          start_date: (Date.iso8601(params["start_date"].to_s) if params["start_date"].present?),
          end_date: (Date.iso8601(params["end_date"].to_s) if params["end_date"].present?)
        }.compact
      end
    end
end
