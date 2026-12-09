# A user's assistant memory: two plain-text documents, Strategy and Other.
# Private to its user. Kept in the user's preferences JSONB, so it is written
# under the same row lock as every other preference.
class Assistant::Memory
  include ActiveModel::Model
  include ActiveModel::Attributes

  DOCUMENTS = %w[strategy other].freeze
  PREFERENCES_KEY = "assistant_memory".freeze
  # Both documents ride in every chat's prompt, a 2,048-token local window
  # included, so each stays short.
  MAX_LENGTH = 2_000

  attribute :strategy, :string, default: ""
  attribute :other, :string, default: ""

  validates :strategy, :other, length: { maximum: MAX_LENGTH }

  attr_reader :user

  def initialize(user)
    @user = user
    super(stored(user.preferences))
  end

  # Saves the given documents only, so a rewrite of one never undoes a
  # concurrent save of the other.
  def update(documents)
    changes = documents.to_h.stringify_keys.slice(*DOCUMENTS).transform_values { |text| normalize(text) }
    assign_attributes(changes)
    return false unless valid?

    user.with_locked_preferences do |prefs|
      prefs[PREFERENCES_KEY] = stored(prefs).merge(changes)
    end
    true
  end

  private
    def stored(preferences)
      memory = preferences.to_h[PREFERENCES_KEY]
      memory.is_a?(Hash) ? memory.slice(*DOCUMENTS) : {}
    end

    def normalize(text)
      text.to_s.gsub("\r\n", "\n").strip
    end
end
