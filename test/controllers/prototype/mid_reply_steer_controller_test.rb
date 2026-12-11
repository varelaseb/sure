require "test_helper"

module Prototype
  class MidReplySteerControllerTest < ActionDispatch::IntegrationTest
    test "GET /prototype/mid-reply-steer renders initial mid-reply state with unique testids" do
      get prototype_mid_reply_steer_path

      assert_response :success
      assert_select "[data-testid='chat-messages']", count: 1
      assert_select "[data-testid='chat-composer']", count: 1
      assert_select "[data-testid='chat-composer-input']", count: 1
      assert_select "[data-testid='chat-composer-submit']", count: 1
      assert_select "[data-testid='assistant-reply-words']", count: 1,
        text: /Found 411 uncategorized transactions\. Starting with the largest merchants first\./
      assert_select "[data-testid='assistant-status']", count: 1, text: /Creating a rule for Rappi/
      assert_select "[data-testid='steer-queue']", count: 0

      chat_ids = css_select("#chat-container [id]").map { |el| el["id"] }
      assert_equal chat_ids.uniq, chat_ids, "expected no duplicate DOM IDs inside chat container"
      assert_select "#chat-container", count: 1
      assert_select "#chat-form", count: 1
    end

    test "GET step flow for queued-strip moves steer from Next step strip to thread once" do
      get prototype_mid_reply_steer_path
      assert_response :success
      run_id = css_select("[data-prototype-mid-reply-steer-run-value]").first["data-prototype-mid-reply-steer-run-value"]

      get prototype_mid_reply_steer_step_path(
        run: run_id,
        direction: "queued-strip",
        phase: "queue",
        content: "Skip transfers and only do March"
      ), headers: { "Accept" => "text/vnd.turbo-stream.html" }

      assert_response :success
      assert_includes response.body, 'data-testid="steer-queue"'
      assert_includes response.body, "Next step"
      assert_includes response.body, "Skip transfers and only do March"

      get prototype_mid_reply_steer_step_path(
        run: run_id,
        direction: "queued-strip",
        phase: "taken"
      ), headers: { "Accept" => "text/vnd.turbo-stream.html" }

      assert_response :success
      assert_not_includes response.body, 'data-testid="steer-queue"'
      assert_includes response.body, "Skip transfers and only do March"
      assert_includes response.body, 'data-steer-phase="taken"'
      assert_includes response.body, "Looking at March uncategorized transactions"

      get prototype_mid_reply_steer_step_path(
        run: run_id,
        direction: "queued-strip",
        phase: "done"
      ), headers: { "Accept" => "text/vnd.turbo-stream.html" }

      assert_response :success
      assert_includes response.body, 'data-steer-phase="complete"'
      assert_includes response.body, "Skipped transfers and categorized 28 March transactions across 6 merchants."
      assert_not_includes response.body, 'data-testid="assistant-status"'
    end

    test "GET step flow for in-thread appends waiting caption then replaces without duplicating" do
      get prototype_mid_reply_steer_path(direction: "in-thread")
      assert_response :success
      run_id = css_select("[data-prototype-mid-reply-steer-run-value]").first["data-prototype-mid-reply-steer-run-value"]

      get prototype_mid_reply_steer_step_path(
        run: run_id,
        direction: "in-thread",
        phase: "queue",
        content: "Skip transfers and only do March"
      ), headers: { "Accept" => "text/vnd.turbo-stream.html" }

      assert_response :success
      assert_includes response.body, 'action="append"'
      assert_includes response.body, "Waiting for next step"
      assert_includes response.body, "Skip transfers and only do March"

      get prototype_mid_reply_steer_step_path(
        run: run_id,
        direction: "in-thread",
        phase: "taken"
      ), headers: { "Accept" => "text/vnd.turbo-stream.html" }

      assert_response :success
      assert_includes response.body, 'action="replace"'
      assert_not_includes response.body, "Waiting for next step"
      assert_includes response.body, "Looking at March uncategorized transactions"
    end
  end
end
