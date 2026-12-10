class CashForecastsController < ApplicationController
  def show
    @forecast = CashForecast.new(Current.family, user: Current.user)
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t(".title"), nil ] ]
  end
end
