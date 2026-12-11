module ComboboxStylesHelper
  # Loads hotwire_combobox.css only on responses that actually render a combobox.
  # Full-page visits emit it in <head> via content_for(:head); Turbo Frame
  # responses (modals/drawers) strip <head>, so emit the stylesheet link inside
  # the frame once.
  def combobox_styles_once
    return if @_combobox_styles_loaded

    @_combobox_styles_loaded = true
    if respond_to?(:turbo_frame_request?) && turbo_frame_request?
      combobox_style_tag
    else
      content_for(:head) { combobox_style_tag }
      nil
    end
  end
end
