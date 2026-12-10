# The addresses of Sure's pages that the assistant may link in an answer. It
# links only what this names, never an address it writes itself, so every link
# opens a page that exists for the user.
class Assistant::PageLink
  # Every page the desktop sidebar lists, plus the two Plan opens. A gated page
  # is named only while the user passes its controller's guard, since it
  # otherwise redirects home instead of opening.
  PAGES = {
    "home" => { route: :root },
    "transactions" => { route: :transactions },
    "bills" => { route: :bills, available: ->(user) { user.preview_features_enabled? && !user.family.recurring_transactions_disabled? } },
    "cash_forecast" => { route: :cash_forecast },
    "reports" => { route: :reports },
    "plan" => { route: :plan, available: ->(user) { user.preview_features_enabled? } },
    "budgets" => { route: :budgets },
    "goals" => { route: :goals, available: ->(user) { user.preview_features_enabled? } },
    "portfolio" => { route: :portfolio, available: ->(user) { user.preview_features_enabled? } }
  }.freeze

  class << self
    def page_names(user)
      PAGES.select { |_, page| page[:available].nil? || page[:available].call(user) }.keys
    end

    # A page by name, with the query the page takes, such as Transactions'
    # `q: { start_date:, end_date: }`.
    def page(name, **query)
      route(PAGES.fetch(name)[:route], **query)
    end

    def record(record)
      route(record.model_name.singular_route_key, record)
    end

    private
      # Absolute where a host is configured, so a client rendering outside the
      # request, such as an MCP client, can follow it; the chat opens either
      # form in place (ApplicationHelper#markdown).
      def route(name, *args, **query)
        host_options = Rails.application.config.action_mailer.default_url_options || {}
        helpers = Rails.application.routes.url_helpers

        if host_options[:host].present?
          helpers.public_send("#{name}_url", *args, **host_options, **query)
        else
          helpers.public_send("#{name}_path", *args, **query)
        end
      end
  end
end
