module Agent
  # Directions and hunches over pi's Extension UI channel (Agent::HostBridge),
  # scoped to the conversation's own user and team. Adding a direction is an
  # attended chat action; updating one and recording hunches are what the
  # foresight run does (Agent::RunPolicy limits those to it when unattended).
  # Never raises into the turn — a failure is { ok: false }.
  class ForesightManager
    RECENT_CHATS = 14.days

    def self.list(conversation, params) = new(conversation, params).list
    def self.add(conversation, params) = new(conversation, params).add
    def self.update(conversation, params) = new(conversation, params).update
    def self.record(conversation, params) = new(conversation, params).record
    def self.pause(conversation, params) = new(conversation, params).pause
    def self.dismiss(conversation, params) = new(conversation, params).dismiss

    def initialize(conversation, params)
      @conversation = conversation
      @params = params
    end

    def list
      guarded do
        { ok: true, directions: directions.order(:created_at).map { |direction| summary(direction) },
          ready_hunches: hunches.ready.newest_first.map { |hunch| hunch_summary(hunch) },
          recent_chats: Conversation.recent_chat_titles(@conversation.user, @conversation.team, since: RECENT_CHATS.ago,
                                                        shared_only: !@conversation.visibility_personal?) }
      end
    end

    def add
      guarded do
        direction = directions.new(title: @params["title"], brief: @params["brief"])
        return failure(direction.errors.full_messages.to_sentence) unless direction.save

        { ok: true, action: "added", id: direction.id, title: direction.title }
      end
    end

    def update
      guarded do
        direction = directions.find_by(id: @params["id"].to_i) || raise(Invalid, "No direction with id #{@params["id"].inspect}.")
        direction.view = @params["view"].to_s.strip if @params.key?("view")
        direction.open_questions = Array(@params["open_questions"]).map { |q| q.to_s.strip }.compact_blank.first(10) if @params.key?("open_questions")
        count_quiet_run(direction) if @params.key?("found_new")
        direction.last_explored_at = Time.current
        direction.save!
        { ok: true, action: "updated", id: direction.id }
      end
    end

    # Pauses a direction that keeps finding nothing, or suggests it while direction.pause is below acting.
    def pause
      guarded do
        direction = directions.active.find_by(id: @params["id"].to_i) || raise(Invalid, "No active direction with id #{@params["id"].inspect}.")
        if direction.quiet_runs < Direction::QUIET_RUNS_TO_PAUSE
          raise Invalid, "#{direction.quiet_runs} quiet #{"run".pluralize(direction.quiet_runs)} in a row so far; " \
                         "pause only after #{Direction::QUIET_RUNS_TO_PAUSE}."
        end
        reason = @params["reason"].to_s.strip.presence || raise(Invalid, "Say why it should pause.")
        act_or_suggest("direction.pause", direction, reason, done: "paused", params: { "op" => "pause", "direction_id" => direction.id }) do
          direction.update!(status: :paused)
        end
      end
    end

    # Sets aside a ready hunch that's outdated or already done, or suggests it while hunch.dismiss is below acting.
    def dismiss
      guarded do
        hunch = hunches.ready.find_by(id: @params["id"].to_i) || raise(Invalid, "No ready hunch with id #{@params["id"].inspect}.")
        reason = @params["reason"].to_s.strip.presence || raise(Invalid, "Say why it's no longer needed.")
        act_or_suggest("hunch.dismiss", hunch, reason, done: "set_aside", params: { "op" => "dismiss", "hunch_id" => hunch.id }) do
          hunch.set_aside!(reason)
        end
      end
    end

    def record
      guarded do
        raise Invalid, "This run already recorded #{Hunch::MAX_PER_RUN} hunches." if recorded_this_run >= Hunch::MAX_PER_RUN

        hunch = hunches.new(
          title: @params["title"], body: @params["body"], why_now: @params["why_now"],
          evidence: evidence, conversation: @conversation, action: action,
          impact: choice(:impact, Hunch.impacts), confidence: choice(:confidence, Hunch.confidences),
          direction: directions.find_by(id: @params["direction_id"]),
          source_memory: UserMemory.for(@conversation.user, @conversation.team).where(kind: %i[goal commitment]).find_by(id: @params["memory_id"])
        )
        raise Invalid, "A hunch needs at least medium impact." if hunch.impact_low?
        raise Invalid, "A hunch needs evidence: at least one source with a url." if hunch.evidence.empty?
        return failure(hunch.errors.full_messages.to_sentence) unless hunch.save

        { ok: true, action: "recorded", id: hunch.id }
      end
    end

    private

    Invalid = Class.new(StandardError)

    def directions = Direction.for(@conversation.user, @conversation.team)
    def hunches = Hunch.for(@conversation.user, @conversation.team)
    def recorded_this_run = hunches.where(conversation: @conversation).count

    # A finding clears the quiet fires and wins over a later quiet update from the same fire.
    def count_quiet_run(direction)
      if ActiveModel::Type::Boolean.new.cast(@params["found_new"])
        direction.quiet_fires = []
        direction.found_in = @conversation.id
      elsif direction.found_in != @conversation.id
        direction.quiet_fires |= [ @conversation.id ]
      end
    end

    # At an acting level, does it (the block) and logs it; below, logs one open suggestion for the user to decide.
    def act_or_suggest(kind, subject, reason, done:, params:)
      user, team = @conversation.user, @conversation.team
      log = { subject: subject, user: user, team: team, conversation: @conversation, rationale: reason,
              summary: Decision.summary_for(user) { I18n.t("decisions.summary.#{kind.tr(".", "_")}", title: subject.title) } }
      if Autonomy.acts?(user, team, kind)
        yield
        Decision.record!(kind, **log)
        { ok: true, action: done, id: subject.id }
      else
        Decision.record!(kind, status: :proposed, params: params, **log) unless Decision.suggested.where(kind: kind).about(subject).exists?
        { ok: true, action: "suggested", id: subject.id, note: "Suggested, not done: the operator decides on the Hunches tab." }
      end
    end

    def hunch_summary(hunch)
      hunch.slice(:id, :title, :why_now, :direction_id).merge(memory_id: hunch.source_memory_id, prepared_at: hunch.created_at.iso8601)
    end

    def summary(direction)
      direction.slice(:id, :title, :brief, :status, :view, :open_questions, :quiet_runs)
               .merge(last_explored_at: direction.last_explored_at&.iso8601)
    end

    def evidence
      Array(@params["evidence"]).filter_map do |source|
        source = { "url" => source } unless source.is_a?(Hash)
        url = source["url"].to_s.strip
        { "title" => source["title"].to_s.strip.presence, "url" => url }.compact if url.match?(%r{\Ahttps?://})
      end.first(10)
    end

    def action
      spec = @params["action"].presence or return
      raise Invalid, "action.kind must be one of: #{Hunch::ACTION_KINDS.join(", ")}." unless Hunch::ACTION_KINDS.include?(spec["kind"])

      team = @conversation.team
      workflow = team.workflows.enabled.named(spec["workflow"]).first or
        raise Invalid, "No enabled workflow named #{spec["workflow"].to_s.inspect} on this team."
      name = spec["project"].presence
      project = name ? team.projects.named(name).first : workflow.default_project
      project or raise Invalid, name ? "No project named #{name.to_s.inspect} on this team." : "Name a project to run #{workflow.name.inspect} on, or set the workflow's default project."
      { "kind" => spec["kind"], "workflow_id" => workflow.id, "project_id" => project.id, "input" => spec["input"].to_s.strip.presence }.compact
    end

    def choice(key, options)
      value = @params[key.to_s].to_s.strip.presence || "medium"
      return value if options.key?(value)

      raise Invalid, "#{key.to_s.capitalize} must be one of: #{options.keys.join(", ")}."
    end

    def guarded
      return failure("Directions and hunches aren't available in this conversation.") unless UserMemory.available_in?(@conversation)

      yield
    rescue Invalid => e
      failure(e.message)
    rescue StandardError => e
      Rails.logger.error("ForesightManager failed for conversation #{@conversation.id}: #{e.class}: #{e.message}")
      failure("Something went wrong saving that.")
    end

    def failure(error) = { ok: false, error: error }
  end
end
