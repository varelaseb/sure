require "test_helper"

class Assistant::MemoryTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
  end

  test "a user with no memory has two empty documents" do
    memory = Assistant::Memory.new(@user)

    assert_equal "", memory.strategy
    assert_equal "", memory.other
  end

  test "saved documents are what the next read returns" do
    assert Assistant::Memory.new(@user).update(strategy: "Pay the highest interest first.", other: "File taxes by April.")

    memory = Assistant::Memory.new(@user.reload)
    assert_equal "Pay the highest interest first.", memory.strategy
    assert_equal "File taxes by April.", memory.other
  end

  test "rewriting one document keeps the other and every other preference" do
    @user.update!(preferences: { "show_balance_updates" => true })
    Assistant::Memory.new(@user).update(strategy: "Highest interest first.", other: "File taxes by April.")

    Assistant::Memory.new(@user.reload).update("strategy" => "Smallest balance first.")

    @user.reload
    memory = Assistant::Memory.new(@user)
    assert_equal "Smallest balance first.", memory.strategy
    assert_equal "File taxes by April.", memory.other
    assert_equal true, @user.preferences["show_balance_updates"]
  end

  test "line endings from a browser form are saved as plain newlines, trimmed" do
    Assistant::Memory.new(@user).update(strategy: "  First line.\r\nSecond line.\r\n")

    assert_equal "First line.\nSecond line.", Assistant::Memory.new(@user.reload).strategy
  end

  test "a document over the limit is refused and nothing is saved" do
    memory = Assistant::Memory.new(@user)

    assert_not memory.update(strategy: "x" * (Assistant::Memory::MAX_LENGTH + 1))
    assert memory.errors[:strategy].any?
    assert_equal "", Assistant::Memory.new(@user.reload).strategy
  end

  test "each user's memory is their own" do
    Assistant::Memory.new(@user).update(strategy: "Pay the family loan first.")

    assert_equal "", Assistant::Memory.new(users(:family_member)).strategy
  end
end
