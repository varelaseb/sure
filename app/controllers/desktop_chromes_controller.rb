class DesktopChromesController < ApplicationController
  layout false

  skip_before_action :sync_family, :detect_os
  skip_after_action :capture_daily_web_usage

  def show
    @desktop_chrome_path = normalized_chrome_path(params[:path])
  end

  private
    def normalized_chrome_path(raw_path)
      return "/" unless raw_path.is_a?(String) && raw_path.match?(%r{\A/(?![/\\])[^[:cntrl:]]*\z})

      URI.parse(raw_path).path.presence || "/"
    rescue URI::InvalidURIError
      "/"
    end
end
