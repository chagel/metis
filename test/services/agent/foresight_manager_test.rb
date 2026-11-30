require "test_helper"

module Agent
  class ForesightManagerTest < ActiveSupport::TestCase
    setup do
      @user = User.create!(email: "fm-#{SecureRandom.hex(4)}@example.com", password: "password123")
      @team = @user.personal_team
      @conversation = @user.conversations.create!(team: @team)
      @direction = Direction.create!(user: @user, team: @team, title: "Renewals")
    end

    def call(op, params = {}) = Agent::ForesightManager.public_send(op, @conversation, params)

    def hunch_params(**overrides)
      { "title" => "Draft reply", "body" => "Hi Acme,", "why_now" => "Renewal is Friday",
        "evidence" => [ { "title" => "Thread", "url" => "https://mail.example/1" } ],
        "impact" => "high", "confidence" => "medium", "direction_id" => @direction.id }.merge(overrides.stringify_keys)
    end

    test "adding a direction creates the user's foresight routine" do
      result = call(:add, "title" => "Proactive agents", "brief" => "What's new")

      assert result[:ok]
      assert_equal "Proactive agents", Direction.find(result[:id]).title
      assert Foresight.routine_for(@user, @team).foresight?
    end

    test "update rewrites the view and open questions and stamps the exploration" do
      direction = Direction.create!(user: @user, team: @team, title: "Payments")
      assert call(:update, "id" => direction.id, "view" => "Stable", "open_questions" => [ "Q1", "" ])[:ok]

      direction.reload
      assert_equal "Stable", direction.view
      assert_equal [ "Q1" ], direction.open_questions
      assert direction.last_explored_at
    end

    test "update can't reach another user's direction" do
      other = User.create!(email: "fm-o-#{SecureRandom.hex(4)}@example.com", password: "password123")
      direction = Direction.create!(user: other, team: other.personal_team, title: "Theirs")
      assert_not call(:update, "id" => direction.id, "view" => "x")[:ok]
    end

    test "record saves a hunch tied to this run" do
      result = call(:record, hunch_params)

      hunch = Hunch.find(result[:id])
      assert hunch.ready?
      assert hunch.impact_high?
      assert_equal @conversation, hunch.conversation
      assert_equal "https://mail.example/1", hunch.evidence.first["url"]
    end

    test "record needs evidence and at least medium impact" do
      assert_match "evidence", call(:record, hunch_params(evidence: [ { "url" => "javascript:alert(1)" } ]))[:error]
      assert_match "impact", call(:record, hunch_params(impact: "low"))[:error]
    end

    test "a hunch Foresight inferred from the operator's data needs only its evidence; an origin is linked when given" do
      inferred = call(:record, hunch_params(direction_id: nil, "evidence" => [ { "title" => "2pm with Acme", "url" => "https://calendar.example/e/1" } ]))
      assert inferred[:ok]
      assert_nil Hunch.find(inferred[:id]).direction

      preference = UserMemory.create!(user: @user, team: @team, content: "short answers", kind: :preference)
      assert_nil Hunch.find(call(:record, hunch_params(direction_id: nil, memory_id: preference.id))[:id]).source_memory

      goal = UserMemory.create!(user: @user, team: @team, content: "renew Acme", kind: :goal)
      result = call(:record, hunch_params(direction_id: nil, memory_id: goal.id))
      assert_equal goal, Hunch.find(result[:id]).source_memory
    end

    test "list includes the operator's recent chat titles, newest first" do
      @user.conversations.create!(team: @team, title: "Old plan", created_at: 30.days.ago)
      @user.conversations.create!(team: @team, title: "Acme renewal terms", created_at: 2.days.ago)
      @user.conversations.create!(team: @team, title: "Board deck", created_at: 1.day.ago)

      assert_equal [ "Board deck", "Acme renewal terms" ], call(:list)[:recent_chats]
    end

    test "a team-visible conversation gets only team-visible chat titles; a personal one gets all of the user's" do
      @user.conversations.create!(team: @team, title: "Private: salary talk", created_at: 1.day.ago)
      @user.conversations.create!(team: @team, title: "Shared: launch plan", visibility: :team, created_at: 2.days.ago)
      shared_run = @user.conversations.create!(team: @team, visibility: :team)

      assert_equal [ "Shared: launch plan" ], Agent::ForesightManager.list(shared_run, {})[:recent_chats]
      assert_equal [ "Private: salary talk", "Shared: launch plan" ], call(:list)[:recent_chats]
    end

    test "record stops at the per-run cap" do
      Hunch::MAX_PER_RUN.times { assert call(:record, hunch_params)[:ok] }
      assert_match "already recorded", call(:record, hunch_params)[:error]
    end

    test "list returns the user's directions" do
      Direction.create!(user: @user, team: @team, title: "Payments")
      assert_equal [ "Renewals", "Payments" ], call(:list)[:directions].map { |d| d["title"] }
    end

    test "a hunch can carry a workflow to start, checked and stored by id" do
      project = @team.projects.create!(name: "Metis")
      workflow = @team.workflows.create!(name: "Ship", default_project: project, steps: [ { "name" => "Build", "prompt" => "Build it" } ])

      result = call(:record, hunch_params("action" => { "kind" => "workflow.start", "workflow" => "Ship", "input" => "Fix #12" }))

      assert result[:ok], result[:error]
      action = Hunch.find(result[:id]).action
      assert_equal({ "kind" => "workflow.start", "workflow_id" => workflow.id, "project_id" => project.id, "input" => "Fix #12" }, action)
      assert_equal "workflow.start", Decision.sole.kind
      assert Decision.sole.proposed?
    end

    test "an action naming no enabled workflow, or no project, is refused" do
      @team.workflows.create!(name: "Off", enabled: false)
      @team.workflows.create!(name: "Loose")

      assert_match "No enabled workflow", call(:record, hunch_params("action" => { "kind" => "workflow.start", "workflow" => "Off" }))[:error]
      assert_match "Name a project", call(:record, hunch_params("action" => { "kind" => "workflow.start", "workflow" => "Loose" }))[:error]
      assert_match "action.kind", call(:record, hunch_params("action" => { "kind" => "message.send" }))[:error]
      assert_equal 0, Hunch.count
    end

    test "below acting, pausing a direction is suggested once and changes nothing" do
      @direction.update!(quiet_fires: [ -1, -2, -3 ])
      result = call(:pause, "id" => @direction.id, "reason" => "Nothing new in three runs")
      call(:pause, "id" => @direction.id, "reason" => "Still nothing")

      assert_equal "suggested", result[:action]
      assert @direction.reload.active?
      suggestion = Decision.suggested.about(@direction).sole
      assert_equal [ "direction.pause", "propose", "Nothing new in three runs" ], [ suggestion.kind, suggestion.level, suggestion.rationale ]
    end

    test "at act with undo, Foresight pauses the direction itself and the pause can be undone" do
      Autonomy.create!(user: @user, team: @team, kind: "direction.pause", level: :act_with_undo)
      @direction.update!(quiet_fires: [ -1, -2, -3 ])

      assert_equal "paused", call(:pause, "id" => @direction.id, "reason" => "Nothing new")[:action]
      assert @direction.reload.paused?

      decision = Decision.undoable.about(@direction).sole
      decision.undo!
      assert @direction.reload.active?
      assert_equal "propose", Autonomy.for(@user, @team).find_by(kind: "direction.pause").level
    end

    test "pausing needs a reason and an active direction" do
      @direction.update!(quiet_fires: [ -1, -2, -3 ])
      assert_match "Say why", call(:pause, "id" => @direction.id)[:error]
      @direction.update!(status: :paused)
      assert_match "No active direction", call(:pause, "id" => @direction.id, "reason" => "x")[:error]
    end

    test "quiet runs are counted across separate fires; a pause needs enough of them and a finding resets the count" do
      explore = ->(found_new) do
        fire = @user.conversations.create!(team: @team)
        Agent::ForesightManager.update(fire, "id" => @direction.id, "view" => "v", "found_new" => found_new)
        Agent::ForesightManager.pause(fire, "id" => @direction.id, "reason" => "Nothing new")
      end

      assert_equal "1 quiet run in a row so far; pause only after 3.", explore.(false)[:error]
      assert_equal "2 quiet runs in a row so far; pause only after 3.", explore.(false)[:error]
      assert_equal "suggested", explore.(false)[:action]
      assert_equal 3, @direction.reload.quiet_runs

      explore.(true)
      assert_equal 0, @direction.reload.quiet_runs
      assert_equal 0, call(:list)[:directions].sole["quiet_runs"]
    end

    test "repeated quiet updates in one fire count once, and a later finding in that fire still resets" do
      @direction.update!(quiet_fires: [ -1 ])
      3.times { call(:update, "id" => @direction.id, "view" => "v", "found_new" => false) }

      assert_equal 2, @direction.reload.quiet_runs
      assert_match "2 quiet runs", call(:pause, "id" => @direction.id, "reason" => "Nothing new")[:error]

      call(:update, "id" => @direction.id, "view" => "v", "found_new" => true)
      call(:update, "id" => @direction.id, "view" => "v", "found_new" => false)
      assert_equal 0, @direction.reload.quiet_runs
    end

    test "two interleaved fires count as two quiet runs, not three" do
      fire_a = @user.conversations.create!(team: @team)
      fire_b = @user.conversations.create!(team: @team)
      quiet = ->(fire) { Agent::ForesightManager.update(fire, "id" => @direction.id, "view" => "v", "found_new" => false) }

      quiet.(fire_a)
      quiet.(fire_b)
      quiet.(fire_a)

      assert_equal 2, @direction.reload.quiet_runs
      assert_match "2 quiet runs", Agent::ForesightManager.pause(fire_a, "id" => @direction.id, "reason" => "x")[:error]
    end

    def ready_hunch = Hunch.create!(user: @user, team: @team, title: "Draft reply", body: "b", direction: @direction,
                                    evidence: [ { "url" => "https://example.com" } ])

    test "list shows the ready hunches Foresight could tidy" do
      hunch = ready_hunch
      Hunch.create!(user: @user, team: @team, title: "Old", body: "b", evidence: [], status: :used)

      assert_equal [ hunch.id ], call(:list)[:ready_hunches].map { it["id"] }
    end

    test "below acting, setting a hunch aside is suggested once and changes nothing" do
      hunch = ready_hunch
      call(:dismiss, "id" => hunch.id, "reason" => "The renewal was signed")
      result = call(:dismiss, "id" => hunch.id, "reason" => "Still done")

      assert_equal "suggested", result[:action]
      assert hunch.reload.ready?
      assert_equal "The renewal was signed", Decision.suggested.where(kind: "hunch.dismiss").sole.rationale
    end

    test "at act with undo, Foresight sets the hunch aside; Undo makes it ready again and reopens its own decision" do
      Autonomy.create!(user: @user, team: @team, kind: "hunch.dismiss", level: :act_with_undo)
      hunch = ready_hunch

      assert_equal "set_aside", call(:dismiss, "id" => hunch.id, "reason" => "Done already")[:action]
      assert hunch.reload.set_aside?
      assert_equal "Done already", hunch.dismiss_reason
      assert_equal "expired", Decision.where(kind: "hunch.prepare").about(hunch).sole.outcome

      Decision.where(kind: "hunch.dismiss").sole.undo!
      assert hunch.reload.ready?
      assert_nil Decision.where(kind: "hunch.prepare").about(hunch).sole.outcome
      assert_equal "propose", Autonomy.for(@user, @team).find_by(kind: "hunch.dismiss").level
    end

    test "setting aside needs a reason and a ready hunch" do
      hunch = ready_hunch
      assert_match "Say why", call(:dismiss, "id" => hunch.id)[:error]
      hunch.use!
      assert_match "No ready hunch", call(:dismiss, "id" => hunch.id, "reason" => "x")[:error]
    end
  end
end
