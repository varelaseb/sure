# The month's verdict, the line under it, and its bar: the pace card's body,
# which the pace screen leads with too.
class UI::PaceCard::Summary < ApplicationComponent
  include UI::PaceCard::Wording

  attr_reader :pace, :currency, :end_date

  def initialize(pace:, currency:, end_date:)
    @pace = pace
    @currency = currency
    @end_date = end_date
  end

  erb_template <<~ERB
    <p class="flex items-center gap-2 text-2xl font-medium text-primary" data-testid="pace-verdict">
      <%= helpers.icon verdict_icon, size: "lg", color: verdict_color %>
      <span><%= verdict_word %></span>
    </p>
    <p class="mt-1 text-base text-secondary privacy-sensitive" data-testid="pace-line"><%= line %></p>
    <div class="mt-4">
      <%= render UI::PaceCard::Bar.new(pace: pace, currency: currency, end_date: end_date) %>
    </div>
  ERB
end
