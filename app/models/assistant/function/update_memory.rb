class Assistant::Function::UpdateMemory < Assistant::Function
  self.changes_data = true

  class << self
    def name
      "update_memory"
    end

    def description
      <<~INSTRUCTIONS
        Rewrites one document of the user's memory, given whole in Session context under Memory.

        - strategy: principles only, such as paying the highest interest first. Which debt is paid first, when, and how much are bills on the debt accounts, never memory.
        - other: anything else the user asked you to remember, such as a dated task with no money.

        Call it when the user states how they want money handled, or asks you to remember or forget something.
        Pass the whole new document, concise: start from its current text, merge the new point in, replace what
        it changes, drop what no longer holds or what the user asked you to forget, and keep the user's own
        wording everywhere else. Never store an amount or date the app's data holds. At most #{Assistant::Memory::MAX_LENGTH} characters.
      INSTRUCTIONS
    end
  end

  def params_schema
    build_schema(
      required: %w[document text],
      properties: {
        document: {
          type: "string",
          enum: Assistant::Memory::DOCUMENTS,
          description: "The document to rewrite"
        },
        text: {
          type: "string",
          description: "The whole new document; empty to clear it"
        }
      }
    )
  end

  def progress_label(params = {})
    if progress_param(params, "document").to_s == "strategy"
      progress_t(:progress_strategy)
    else
      progress_t
    end
  end

  def call(params = {})
    document = params["document"].to_s
    unless Assistant::Memory::DOCUMENTS.include?(document)
      return { success: false, error: "invalid_document", message: "document must be one of: #{Assistant::Memory::DOCUMENTS.join(", ")}." }
    end

    memory = Assistant::Memory.new(user)
    previous = memory.public_send(document)

    if memory.update(document => params["text"])
      { success: true, document: document, text: memory.public_send(document), previous: previous }
    else
      { success: false, error: "too_long", message: "Keep the #{document} document under #{Assistant::Memory::MAX_LENGTH} characters; shorten it and retry." }
    end
  end
end
