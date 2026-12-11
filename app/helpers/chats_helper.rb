module ChatsHelper
  def chat_frame
    :sidebar_chat
  end

  def chat_navigation_frame
    @full_page_chat_navigation ? "_top" : chat_frame
  end

  def chat_thread_href(chat)
    return chat_path(chat) unless @prototype_chat_back

    prototype_chat_back_chat_path(chat, **prototype_chat_back_params)
  end

  def chat_threads_list_href(chat)
    if @prototype_chat_back
      prototype_chat_back_path(**prototype_chat_back_params)
    else
      chat.new_record? ? chats_path : chats_path(previous_chat_id: chat.id)
    end
  end

  def prototype_chat_back_params
    @chat_back_direction == "labeled-back" ? { direction: "labeled-back" } : {}
  end

  def chat_view_path(chat)
    return new_chat_path if params[:chat_view] == "new"
    return chats_path if chat.nil? || params[:chat_view] == "all"

    chat.persisted? ? chat_path(chat) : new_chat_path
  end
end
