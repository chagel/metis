require "test_helper"

module Agent
  class MemoryManagerTest < ActiveSupport::TestCase
    setup do
      @user = User.create!(email: "mm-#{SecureRandom.hex(4)}@example.com", password: "password123")
      @team = @user.personal_team
      @conversation = @user.conversations.create!(team: @team)
    end

    def remember(params) = Agent::MemoryManager.remember(@conversation, params)

    test "remember records an inferred, low-confidence memory by default" do
      result = remember("content" => "prefers tables when comparing", "kind" => "experience")

      assert result[:ok]
      memory = UserMemory.find(result[:id])
      assert_equal "prefers tables when comparing", memory.content
      assert memory.source_inferred?
      assert memory.confidence_low?
      assert_equal @conversation, memory.source_conversation
    end

    test "a stated memory defaults to high confidence" do
      result = remember("content" => "no em dashes", "kind" => "correction", "source" => "stated")
      assert_equal "high", result[:confidence]
    end

    test "remember rejects an unknown kind" do
      result = remember("content" => "x", "kind" => "vibe")
      assert_not result[:ok]
      assert_match(/Kind must be one of/, result[:error])
    end

    test "update and forget act only on this user's memories in this team" do
      own = UserMemory.create!(user: @user, team: @team, content: "uses Go", kind: :fact)
      other_user = User.create!(email: "mm2-#{SecureRandom.hex(4)}@example.com", password: "password123")
      theirs = UserMemory.create!(user: other_user, team: other_user.personal_team, content: "theirs", kind: :fact)

      assert Agent::MemoryManager.update(@conversation, "id" => own.id, "confidence" => "medium")[:ok]
      assert own.reload.confidence_medium?

      refused = Agent::MemoryManager.forget(@conversation, "id" => theirs.id)
      assert_not refused[:ok]
      assert UserMemory.exists?(theirs.id)

      assert Agent::MemoryManager.forget(@conversation, "id" => own.id)[:ok]
      assert_not UserMemory.exists?(own.id)
    end

    test "note_applied stamps last_applied_at on this user's memories only" do
      own = UserMemory.create!(user: @user, team: @team, content: "short answers", kind: :preference)
      result = Agent::MemoryManager.note_applied(@conversation, "ids" => [ own.id, 999_999 ])

      assert_equal 1, result[:noted]
      assert own.reload.last_applied_at.present?
    end

    test "memory is unavailable inside a workflow run" do
      project = @team.projects.create!(name: "P")
      workflow = @team.workflows.create!(name: "W", steps: [ { "name" => "s", "prompt" => "p", "gate" => "auto", "run" => "cloud" } ])
      run = WorkflowRun.start(team: @team, user: @user, project: project, workflow: workflow, input: "go", autostart: false)

      result = Agent::MemoryManager.remember(run.conversation, "content" => "x", "kind" => "fact")
      assert_not result[:ok]
      assert_match(/isn't available/, result[:error])
    end

    test "memory is unavailable once the user has left the team" do
      team = Team.create!(name: "Gone #{SecureRandom.hex(2)}")
      conversation = @user.conversations.create!(team: team)

      result = Agent::MemoryManager.remember(conversation, "content" => "x", "kind" => "fact")
      assert_not result[:ok]
      assert_not UserMemory.for(@user, team).exists?
    end

    test "new wording resets provenance to inferred from this conversation" do
      earlier = @user.conversations.create!(team: @team)
      memory = UserMemory.create!(user: @user, team: @team, content: "no em dashes", kind: :correction,
                                  source: :stated, confidence: :high, source_conversation: earlier)

      result = Agent::MemoryManager.update(@conversation, "id" => memory.id, "content" => "no dashes of any kind")

      assert result[:ok]
      memory.reload
      assert memory.source_inferred?
      assert memory.confidence_low?
      assert_equal @conversation, memory.source_conversation
    end

    test "new wording the user stated stays stated" do
      memory = UserMemory.create!(user: @user, team: @team, content: "uses Go", kind: :fact, source: :inferred)
      Agent::MemoryManager.update(@conversation, "id" => memory.id, "content" => "uses Go and Rust", "source" => "stated")

      assert memory.reload.source_stated?
      assert memory.confidence_high?
    end

    test "a confidence-only update keeps provenance" do
      earlier = @user.conversations.create!(team: @team)
      memory = UserMemory.create!(user: @user, team: @team, content: "uses Go", kind: :fact,
                                  source: :stated, confidence: :medium, source_conversation: earlier)
      Agent::MemoryManager.update(@conversation, "id" => memory.id, "content" => "uses Go", "confidence" => "high")

      memory.reload
      assert memory.source_stated?
      assert memory.confidence_high?
      assert_equal earlier, memory.source_conversation
    end

    test "results don't echo the memory text" do
      result = remember("content" => "prefers tables", "kind" => "preference")
      assert_not result.key?(:content)
    end

    test "note_applied records the ids on this turn's reply" do
      own = UserMemory.create!(user: @user, team: @team, content: "short answers", kind: :preference)
      reply = @conversation.messages.create!(role: :assistant, streaming_status: :streaming)

      Agent::MemoryManager.note_applied(@conversation, "ids" => [ own.id, 999_999 ])

      assert_equal [ own.id ], reply.reload.applied_memory_ids
    end

    test "note_correction marks the previous finished reply in this conversation" do
      earlier = @conversation.messages.create!(role: :assistant, content: "long answer", streaming_status: :done)
      @conversation.messages.create!(role: :assistant, streaming_status: :streaming)

      result = Agent::MemoryManager.note_correction(@conversation, "note" => "wanted it shorter")

      assert result[:ok]
      assert earlier.reload.corrected_at
      assert_equal "wanted it shorter", earlier.correction_note
    end

    test "note_correction marks a cancelled previous reply, not an older one" do
      older = @conversation.messages.create!(role: :assistant, content: "old", streaming_status: :done)
      cancelled = @conversation.messages.create!(role: :assistant, content: "half", streaming_status: :canceled)
      @conversation.messages.create!(role: :assistant, streaming_status: :streaming)

      Agent::MemoryManager.note_correction(@conversation, "note" => "not that")

      assert cancelled.reload.corrected_at
      assert_nil older.reload.corrected_at
    end

    test "note_correction refuses when there's no earlier reply" do
      assert_not Agent::MemoryManager.note_correction(@conversation, "note" => "x")[:ok]
    end

    test "report starts at the previous review" do
      memory = UserMemory.create!(user: @user, team: @team, content: "short answers", kind: :preference)
      routine = MemoryReview.routine_for(@user, @team)
      previous = @user.conversations.create!(team: @team, routine: routine, created_at: 2.days.ago)
      current = @user.conversations.create!(team: @team, routine: routine)

      result = Agent::MemoryManager.report(current, {})

      assert result[:ok]
      assert_equal previous.created_at.iso8601, result[:since]
      assert_includes result[:memories].map { |m| m[:id] }, memory.id
    end

    test "every agent change lands in the memory history with its reason" do
      id = remember("content" => "likes tables", "kind" => "preference", "reason" => "said so twice")[:id]
      Agent::MemoryManager.update(@conversation, "id" => id, "content" => "likes tables for comparisons", "reason" => "narrowed")
      Agent::MemoryManager.forget(@conversation, "id" => id, "reason" => "stale")

      changes = MemoryChange.for(@user, @team).order(:id)
      assert_equal %w[created updated forgotten], changes.map(&:action)
      assert changes.all?(&:by_chat?)
      assert_equal [ "said so twice", "narrowed", "stale" ], changes.map(&:reason)
      assert_equal "likes tables", changes.second.before["content"]
      assert_equal "likes tables for comparisons", changes.second.after["content"]
      assert_equal "likes tables for comparisons", changes.third.before["content"]
      assert_nil changes.third.user_memory_id
    end

    test "an update that changes only confidence is recorded too; a no-op isn't" do
      id = remember("content" => "x", "kind" => "fact")[:id]
      Agent::MemoryManager.update(@conversation, "id" => id, "confidence" => "medium")
      Agent::MemoryManager.update(@conversation, "id" => id, "confidence" => "medium")

      updates = MemoryChange.for(@user, @team).updated
      assert_equal 1, updates.count
      assert_equal %w[low medium], [ updates.first.before["confidence"], updates.first.after["confidence"] ]
    end

    test "changes made by the nightly review are attributed to it" do
      routine = MemoryReview.ensure_for(@user, @team)
      review = @user.conversations.create!(team: @team, routine: routine)
      Agent::MemoryManager.remember(review, "content" => "keeps PRs small", "kind" => "preference")

      assert MemoryChange.for(@user, @team).last.by_review?
    end

    test "a commitment or goal can carry a due date; other kinds can't" do
      result = remember("content" => "send the deck", "kind" => "commitment", "due" => "2026-12-04")
      assert_equal "2026-12-04", result[:due]
      assert_equal Date.new(2026, 12, 4), UserMemory.find(result[:id]).due_on

      assert_match "date like", remember("content" => "x", "kind" => "goal", "due" => "Friday")[:error]
      assert_not remember("content" => "short answers", "kind" => "preference", "due" => "2026-12-04")[:ok]

      Agent::MemoryManager.update(@conversation, "id" => result[:id], "due" => "")
      assert_nil UserMemory.find(result[:id]).due_on
      assert_equal %w[2026-12-04], MemoryChange.for(@user, @team).updated.map { it.before["due_on"] }.compact
    end

    test "once an undo drops memory writes to propose, the review suggests changes instead of making them" do
      kept = UserMemory.create!(user: @user, team: @team, content: "lives in Paris", kind: :fact)
      Autonomy.create!(user: @user, team: @team, kind: "memory.write", level: :propose)
      review = @user.conversations.create!(team: @team, routine: MemoryReview.ensure_for(@user, @team))

      added = Agent::MemoryManager.remember(review, "content" => "likes tea", "kind" => "preference", "reason" => "said so")
      changed = Agent::MemoryManager.update(review, "id" => kept.id, "content" => "lives in Lyon")
      gone = Agent::MemoryManager.forget(review, "id" => kept.id)

      assert_equal %w[suggested suggested suggested], [ added, changed, gone ].map { it[:action] }
      assert_equal [ "lives in Paris" ], UserMemory.for(@user, @team).pluck(:content)
      suggestions = Decision.suggested.order(:id)
      assert_equal %w[created updated forgotten], suggestions.map { it.params["op"] }
      assert_equal [ "lives in Paris", "lives in Lyon" ], suggestions.second.params["changes"]["content"]
      assert suggestions.all? { it.propose? && it.suggestion_open? }

      assert_equal "remembered", remember("content" => "uses vim", "kind" => "fact")[:action]
    end

    test "a suggestion pins the memory as first read, so an edit landing before it's saved makes Apply refuse" do
      memory = UserMemory.create!(user: @user, team: @team, content: "lives in Paris", kind: :fact)
      Autonomy.create!(user: @user, team: @team, kind: "memory.write", level: :propose)
      review = @user.conversations.create!(team: @team, routine: MemoryReview.ensure_for(@user, @team))
      edit_mid_suggestion = lambda do |*|
        UserMemory.find(memory.id).edit_by_user(content: "lives in Rome")
        false
      end

      with_stub(Autonomy, :acts?, edit_mid_suggestion) { Agent::MemoryManager.forget(review, "id" => memory.id) }

      assert_raises(Decision::CannotApply) { Decision.suggested.sole.apply! }
      assert_equal "lives in Rome", memory.reload.content
    end

    test "a suggested edit records only the fields it changes, and Apply changes only those" do
      memory = UserMemory.create!(user: @user, team: @team, content: "renew the lease", kind: :commitment, due_on: Date.new(2026, 12, 3))
      Autonomy.create!(user: @user, team: @team, kind: "memory.write", level: :propose)
      review = @user.conversations.create!(team: @team, routine: MemoryReview.ensure_for(@user, @team))

      Agent::MemoryManager.update(review, "id" => memory.id, "due" => "")

      decision = Decision.suggested.sole
      assert_equal({ "due_on" => [ "2026-12-03", nil ] }, decision.params["changes"])
      memory.update_columns(confidence: UserMemory.confidences[:high])
      decision.apply!
      assert_nil memory.reload.due_on
      assert memory.confidence_high?
    end
  end
end
