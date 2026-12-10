# Reports each save and destroy to the assistant tool call running on this
# thread, if any (Assistant::ChangeLog).
module Assistant::ChangeLog::Tracked
  extend ActiveSupport::Concern

  included do
    after_save { Assistant::ChangeLog.current&.track(self) }
    after_destroy { Assistant::ChangeLog.current&.track(self, destroyed: true) }
  end
end
