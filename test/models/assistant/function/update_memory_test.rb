require "test_helper"

class Assistant::Function::UpdateMemoryTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @fn = Assistant::Function::UpdateMemory.new(@user)
  end

  test "is in every user's tool list, a guest's included" do
    assert_includes Assistant.function_classes(@user), Assistant::Function::UpdateMemory
    assert_includes Assistant.function_classes(users(:intro_user)), Assistant::Function::UpdateMemory
  end

  test "rewrites the named document whole and returns what it replaced" do
    Assistant::Memory.new(@user).update(strategy: "Pay the car loan first.", other: "File taxes by April.")

    result = @fn.call("document" => "strategy", "text" => "Pay the highest interest debt first.")

    assert result[:success]
    assert_equal "Pay the car loan first.", result[:previous]
    memory = Assistant::Memory.new(@user.reload)
    assert_equal "Pay the highest interest debt first.", memory.strategy
    assert_equal "File taxes by April.", memory.other
  end

  test "forgetting rewrites the document without the forgotten point" do
    Assistant::Memory.new(@user).update(strategy: "Pay order: family loan, then cards.")

    assert @fn.call("document" => "strategy", "text" => "")[:success]
    assert_equal "", Assistant::Memory.new(@user.reload).strategy
  end

  test "refuses an unknown document" do
    result = @fn.call("document" => "notes", "text" => "x")

    assert_not result[:success]
    assert_equal "invalid_document", result[:error]
  end

  test "refuses a document over the limit and keeps the old one" do
    Assistant::Memory.new(@user).update(other: "File taxes by April.")

    result = @fn.call("document" => "other", "text" => "x" * (Assistant::Memory::MAX_LENGTH + 1))

    assert_not result[:success]
    assert_equal "File taxes by April.", Assistant::Memory.new(@user.reload).other
  end
end
