module Agent
  # The agent's writes to what it has learned about the operator, over pi's
  # Extension UI channel (Agent::HostBridge). Scoped to the conversation's own
  # user and team, so a turn can only ever touch that user's memories; not
  # admin-gated. Never raises into the turn — a failure is { ok: false }.
  class MemoryManager
    def self.remember(conversation, params) = new(conversation, params).remember
    def self.update(conversation, params) = new(conversation, params).update
    def self.forget(conversation, params) = new(conversation, params).forget
    def self.note_applied(conversation, params) = new(conversation, params).note_applied
    def self.note_correction(conversation, params) = new(conversation, params).note_correction
    def self.report(conversation, params) = new(conversation, params).report

    def initialize(conversation, params)
      @conversation = conversation
      @params = params
    end

    def remember
      guarded do
        memory = memories.new(content: @params["content"], kind: choice(:kind, UserMemory.kinds))
        assign_provenance(memory)
        assign_due(memory)
        suggesting? ? suggest(memory, "created") : persist(stamp(memory), "remembered")
      end
    end

    def update
      guarded do
        memory = stamp(find)
        memory.kind = choice(:kind, UserMemory.kinds) if @params.key?("kind")
        memory.content = @params["content"] if @params.key?("content")
        if memory.content_changed?
          assign_provenance(memory)
        elsif @params.key?("confidence")
          memory.confidence = choice(:confidence, UserMemory.confidences)
        end
        assign_due(memory)
        suggesting? ? suggest(memory, "updated") : persist(memory, "updated")
      end
    end

    def forget
      guarded do
        memory = find
        next suggest(memory, "forgotten") if suggesting?

        stamp(memory).destroy!
        { ok: true, action: "forgotten", id: memory.id }
      end
    end

    def note_applied
      guarded do
        ids = memories.where(id: Array(@params["ids"]).map(&:to_i)).pluck(:id)
        memories.where(id: ids).update_all(last_applied_at: Time.current)
        reply = @conversation.inflight_message
        reply&.update_columns(applied_memory_ids: reply.applied_memory_ids | ids)
        { ok: true, noted: ids.size }
      end
    end

    def note_correction
      guarded do
        reply = @conversation.messages.assistant.where.not(streaming_status: %i[pending streaming]).chronological.last
        raise Invalid, "There's no earlier reply in this conversation to mark as corrected." unless reply

        reply.update!(corrected_at: Time.current, correction_note: @params["note"].to_s.strip.truncate(UserMemory::MAX_CONTENT))
        { ok: true, corrected: reply.id }
      end
    end

    def report
      guarded do
        since = MemoryReview.window_start(@conversation.user, @conversation.team, before: @conversation.created_at)
        { ok: true, **Agent::MemoryReport.new(@conversation.user, @conversation.team, since: since).to_h }
      end
    end

    private

    Invalid = Class.new(StandardError)

    def memories = UserMemory.for(@conversation.user, @conversation.team)

    # New wording is a new claim, so it never inherits an earlier "stated".
    def assign_provenance(memory)
      memory.source = choice(:source, UserMemory.sources, default: "inferred")
      memory.confidence = choice(:confidence, UserMemory.confidences, default: memory.source_stated? ? "high" : "low")
      memory.source_conversation = @conversation
    end

    # "" clears it; a date is only kept on a commitment or goal (validated).
    def assign_due(memory)
      return unless @params.key?("due")

      memory.due_on = @params["due"].presence && Date.iso8601(@params["due"].to_s)
    rescue Date::Error
      raise Invalid, "Due must be a date like 2026-12-03."
    end

    # The row lock makes the memory and its latest change one consistent read for a suggestion.
    def find
      UserMemory.transaction do
        memory = memories.lock.find_by(id: @params["id"].to_i) || raise(Invalid, "No memory with id #{@params["id"].inspect}.")
        @seen_change_id = memory.memory_changes.pick(:id)
        memory
      end
    end

    def choice(key, options, default: nil)
      value = @params[key.to_s].to_s.strip.presence || default
      return value if options.key?(value)

      raise Invalid, "#{key.to_s.capitalize} must be one of: #{options.keys.join(", ")}."
    end

    def persist(memory, action)
      return failure(memory.errors.full_messages.join("; ")) unless memory.save

      { ok: true, action: action, id: memory.id, kind: memory.kind, source: memory.source, confidence: memory.confidence,
        due: memory.due_on&.iso8601 }.compact
    end

    # The review at propose (after an undo) suggests its changes; the user applies them.
    def review? = @conversation.routine&.memory_review?

    def suggesting? = review? && !Autonomy.acts?(@conversation.user, @conversation.team, "memory.write")

    # op is the MemoryChange action it would record; change_id pins the memory as seen; changes are [from, to].
    def suggest(memory, op)
      return failure(memory.errors.full_messages.join("; ")) unless op == "forgotten" || memory.valid?

      user = @conversation.user
      decision = Decision.record!(
        "memory.write", status: :proposed, subject: memory.persisted? ? memory : @conversation, user: user,
        team: @conversation.team, conversation: @conversation, rationale: @params["reason"],
        summary: MemoryChange.summary(user, op, memory.content),
        params: { "op" => op, "memory_id" => memory.id, "change_id" => @seen_change_id,
                  "attrs" => (memory.snapshot if op == "created"),
                  "changes" => (memory.changes.slice(*UserMemory::SNAPSHOT) if op == "updated") }.compact
      )
      return failure("Something went wrong saving the suggestion.") unless decision

      { ok: true, action: "suggested", id: decision.id, note: "Suggested, not made: the user applies or dismisses it on their memory page." }
    end

    def stamp(memory)
      memory.changed_by(review? ? :review : :chat,
                        conversation: @conversation, reason: @params["reason"])
    end

    def guarded
      return failure("Memory isn't available in this conversation.") unless UserMemory.available_in?(@conversation)

      yield
    rescue Invalid => e
      failure(e.message)
    rescue StandardError => e
      Rails.logger.error("MemoryManager failed for conversation #{@conversation.id}: #{e.class}: #{e.message}")
      failure("Something went wrong saving the memory.")
    end

    def failure(error) = { ok: false, error: error }
  end
end
