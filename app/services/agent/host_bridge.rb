module Agent
  # Synchronous host calls from a sandboxed pi extension back into Metis, over
  # pi's Extension UI sub-protocol — the only sandbox→host channel pi exposes
  # (see docs/connectors.md and the pi-agent-rb ExtensionUI). The extension
  # calls `ctx.ui.input("metis:<op>", <json params>)`; pi forwards an
  # `extension_ui_request`; Agent::Adapters::Pi routes the "metis:"-prefixed
  # ones here and returns the JSON string as the dialog value, which the
  # extension parses into the tool result the model sees.
  #
  # Reads and writes both go through here. The sandbox never holds Metis
  # credentials — it only sends a request; HostBridge does the work and
  # authorizes it server-side (admin for create/update/skill writes, membership
  # for start, the conversation's own user for memory), always within the
  # conversation's team, so a sandbox can't widen
  # its own scope. Writes delegate to Agent::WorkflowHandoff / WorkflowAuthoring
  # / SkillManager, which return `{ ok:, ... }` the agent relays in its reply.
  class HostBridge
    PREFIX = "metis:".freeze

    # Allowlist — only these ops are dispatchable, and each maps to a method.
    OPS = %w[
      get_workflow get_project start_workflow create_workflow update_workflow
      list_skills create_skill update_skill propose_skill
      list_routines create_routine update_routine
      remember update_memory forget_memory note_memory_applied note_memory_correction memory_report
      list_directions add_direction update_direction pause_direction record_hunch dismiss_hunch
    ].freeze
    DENIED = ->(op) { { ok: false, error: "#{op} isn't allowed in an unattended routine run. Say what you would have done; the operator can do it." }.to_json }

    # Build an `extension_ui:` handler bound to this conversation. It services
    # "metis:"-prefixed dialog requests as host calls and cancels everything
    # else (a genuine user dialog has nowhere to go in async web chat).
    def self.handler(conversation, policy: nil)
      lambda do |request|
        next log_notification(conversation, request) if request.method == :notify

        op = request.title.to_s
        next nil unless op.start_with?(PREFIX)

        call(conversation, op.delete_prefix(PREFIX), params_from(request), policy)
      end
    end

    # pi reports MCP servers that failed or need sign-in only through
    # `ctx.ui.notify`; with no TUI to show it, the log is where it surfaces.
    def self.log_notification(conversation, request)
      level = { "error" => :error, "warning" => :warn }.fetch(request.notify_type.to_s, :info)
      Rails.logger.public_send(level, "pi notify (conversation #{conversation.id}): #{request.message}")
      nil
    end

    def self.params_from(request)
      JSON.parse(request.placeholder.to_s)
    rescue JSON::ParserError
      {}
    end

    # Returns a JSON string for the model, or nil to cancel the dialog. Runs
    # on the gem's per-request thread, so it checks out its own AR connection.
    # Never raises — a failed host call cancels the dialog, it doesn't crash
    # the turn.
    def self.call(conversation, op, params, policy = nil)
      return nil unless OPS.include?(op)

      ActiveRecord::Base.connection_pool.with_connection do
        next DENIED.call(op) unless (policy || RunPolicy.for(conversation)).op_allowed?(op)

        new(conversation, params || {}).public_send(op)
      end
    rescue StandardError => e
      Rails.logger.error("HostBridge #{op} failed for conversation #{conversation.id}: #{e.class}: #{e.message}")
      nil
    end

    def initialize(conversation, params)
      @conversation = conversation
      @params = params
    end

    def get_workflow
      workflow = @conversation.team.workflows.named(@params["name"].to_s).first
      return nil unless workflow

      JSON.generate(
        name: workflow.name,
        description: workflow.description,
        enabled: workflow.enabled,
        default_project: workflow.default_project&.name,
        steps: workflow.steps
      )
    end

    def get_project
      project = @conversation.team.projects.named(@params["name"].to_s).first
      return nil unless project

      JSON.generate(
        name: project.name,
        about: project.about,
        github_repo: project.github_repo,
        linear_project: project.linear_project
      )
    end

    def start_workflow
      JSON.generate(Agent::WorkflowHandoff.from_tool_call(@conversation, @params))
    end

    def create_workflow
      JSON.generate(Agent::WorkflowAuthoring.create(@conversation, @params))
    end

    def update_workflow
      JSON.generate(Agent::WorkflowAuthoring.update(@conversation, @params))
    end

    def list_skills
      JSON.generate(Agent::SkillManager.list(@conversation))
    end

    def create_skill
      JSON.generate(Agent::SkillManager.create(@conversation, @params))
    end

    def update_skill
      JSON.generate(Agent::SkillManager.update(@conversation, @params))
    end

    def propose_skill
      JSON.generate(Agent::SkillManager.propose(@conversation, @params))
    end

    def list_routines
      JSON.generate(Agent::RoutineManager.list(@conversation))
    end

    def create_routine
      JSON.generate(Agent::RoutineManager.create(@conversation, @params))
    end

    def update_routine
      JSON.generate(Agent::RoutineManager.update(@conversation, @params))
    end

    def remember
      JSON.generate(Agent::MemoryManager.remember(@conversation, @params))
    end

    def update_memory
      JSON.generate(Agent::MemoryManager.update(@conversation, @params))
    end

    def forget_memory
      JSON.generate(Agent::MemoryManager.forget(@conversation, @params))
    end

    def note_memory_applied
      JSON.generate(Agent::MemoryManager.note_applied(@conversation, @params))
    end

    def note_memory_correction
      JSON.generate(Agent::MemoryManager.note_correction(@conversation, @params))
    end

    def memory_report
      JSON.generate(Agent::MemoryManager.report(@conversation, @params))
    end

    def list_directions
      JSON.generate(Agent::ForesightManager.list(@conversation, @params))
    end

    def add_direction
      JSON.generate(Agent::ForesightManager.add(@conversation, @params))
    end

    def update_direction
      JSON.generate(Agent::ForesightManager.update(@conversation, @params))
    end

    def pause_direction
      JSON.generate(Agent::ForesightManager.pause(@conversation, @params))
    end

    def dismiss_hunch
      JSON.generate(Agent::ForesightManager.dismiss(@conversation, @params))
    end

    def record_hunch
      JSON.generate(Agent::ForesightManager.record(@conversation, @params))
    end
  end
end
