require "test_helper"
require "open3"

class ApplicationRecordTest < ActiveSupport::TestCase
  # Assistant's tool classes name models in their class bodies, so a model that
  # loaded Assistant while itself mid-autoload raised NameError. Needs a process
  # that has loaded nothing yet; this one already has.
  test "a model loads first without loading Assistant" do
    script = "RecurringTransaction; print Object.autoload?(:Assistant) ? 'unloaded' : 'loaded'"
    out, err, status = Open3.capture3(
      { "RAILS_ENV" => "test", "CI" => nil },
      Rails.root.join("bin/rails").to_s, "runner", script,
      chdir: Rails.root.to_s
    )

    assert status.success?, err
    assert_equal "unloaded", out.lines.last
  end
end
