class AddChatSearchIndexes < ActiveRecord::Migration[8.1]
  MESSAGE_SEARCH_PREDICATE = "type IN ('UserMessage', 'AssistantMessage') AND status = 'complete' AND debug = false AND reasoning = false".freeze

  def change
    enable_extension "pg_trgm" unless extension_enabled?("pg_trgm")

    add_column :messages,
      :search_vector,
      :virtual,
      type: :tsvector,
      as: "to_tsvector('simple', left(coalesce(content, ''), 200000)) || to_tsvector('english', left(coalesce(content, ''), 200000))",
      stored: true

    add_index :messages,
      :search_vector,
      using: :gin,
      where: MESSAGE_SEARCH_PREDICATE,
      name: "index_messages_on_search_vector_searchable"

    add_index :messages,
      :content,
      using: :gin,
      opclass: :gin_trgm_ops,
      where: MESSAGE_SEARCH_PREDICATE,
      name: "index_messages_on_content_trgm_searchable"

    add_index :chats,
      "(to_tsvector('simple', coalesce(title, '')) || to_tsvector('english', coalesce(title, '')))",
      using: :gin,
      name: "index_chats_on_title_search_vector"

    add_index :chats,
      :title,
      using: :gin,
      opclass: :gin_trgm_ops,
      name: "index_chats_on_title_trgm"

    add_index :chats,
      [ :user_id, :updated_at ],
      name: "index_chats_on_user_id_and_updated_at"

    add_index :messages,
      [ :chat_id, :created_at ],
      name: "index_messages_on_chat_id_and_created_at"
  end
end
