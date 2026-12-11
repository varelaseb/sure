class UserMessage < Message
  attr_accessor :skip_auto_ask

  validates :content, presence: true
  validates :ai_model, presence: true

  after_create_commit :request_response_later, if: :auto_ask_on_create?
  after_commit :broadcast_steer_queue_update, on: [ :create, :destroy ], if: :pending?

  def role
    "user"
  end

  def request_response_later
    chat.ask_assistant_later(self)
  end

  def request_response(assistant_message: nil)
    chat.ask_assistant(self, assistant_message: assistant_message)
  end

  private
    def broadcast?
      super && !pending?
    end

    def auto_ask_on_create?
      !skip_auto_ask && !pending?
    end

    def broadcast_steer_queue_update
      chat.broadcast_steer_queue unless skip_broadcast
    end
end
