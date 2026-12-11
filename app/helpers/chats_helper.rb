module ChatsHelper
  def chat_frame
    :sidebar_chat
  end

  def sidebar_chat_frame_request?
    turbo_frame_request_id == chat_frame.to_s
  end

  def full_page_chat_navigation?
    !sidebar_chat_frame_request?
  end

  def chat_navigation_frame
    chat_frame if sidebar_chat_frame_request?
  end

  def chat_view_path(chat)
    return new_chat_path if params[:chat_view] == "new"
    return chats_path if chat.nil? || params[:chat_view] == "all"

    chat.persisted? ? chat_path(chat) : new_chat_path
  end
end
