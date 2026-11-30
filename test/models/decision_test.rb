require "test_helper"

class DecisionTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(email: "dc-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @team = @user.personal_team
    @review = @user.conversations.create!(team: @team)
  end

  def review_write(content = "prefers short answers")
    UserMemory.new(user: @user, team: @team, content: content, kind: :fact).tap do
      it.changed_by(:review, conversation: @review, reason: "said so twice").save!
    end
  end

  test "a review write is logged as acting with an undo window" do
    review_write
    decision = Decision.sole

    assert decision.act_with_undo?
    assert decision.done?
    assert_equal "Learned: prefers short answers", decision.summary
    assert_equal "said so twice", decision.rationale
    assert_equal @review, decision.conversation
    assert_in_delta 1.day.from_now, decision.undo_until, 5
  end

  test "a write in chat or by the user isn't a decision Metis made on its own" do
    memory = UserMemory.create!(user: @user, team: @team, content: "fact", kind: :fact)
    memory.edit_by_user(content: "a fact")
    memory.save!
    assert_equal 0, Decision.count
  end

  test "the user editing or forgetting a review write in its window settles it then; the rest are kept" do
    review_write
    edited = review_write("uses vim")
    gone = review_write("lives in Paris")
    decisions = Decision.where(kind: "memory.write").order(:id).to_a

    edited.edit_by_user(content: "uses neovim")
    edited.save!
    gone.forget_by_user!
    assert_equal [ nil, "accepted_edited", "undone" ], decisions.map { it.reload.outcome }

    travel 25.hours do
      Decision.settle_due!
    end
    assert_equal %w[accepted_unchanged accepted_edited undone], decisions.map { it.reload.outcome }
  end

  test "what the user does after the window, before the hourly settle runs, doesn't count" do
    memory = review_write
    travel 25.hours do
      memory.edit_by_user(content: "prefers long answers")
      memory.save!
      Decision.settle_due!
    end
    assert_equal "accepted_unchanged", Decision.sole.outcome
  end

  test "a failed settle never stops a workflow gate from moving on" do
    run = @team.workflow_runs.create!(conversation: @user.conversations.create!(team: @team), status: :awaiting_approval)
    run.tasks.create!(name: "Draft", gate: :approval, status: :awaiting_approval, position: 0)

    with_stub(Decision, :open, -> { raise ActiveRecord::StatementInvalid, "log down" }) do
      run.approve_current_gate!(by: @user)
    end
    assert run.reload.running?
    assert run.tasks.first.completed?
  end

  test "a summary is written in the user's language, not the job's" do
    @user.update!(language: "zh-CN")
    review_write
    assert_equal "学到：prefers short answers", Decision.sole.summary
  end

  test "an action still in its window stays open" do
    review_write
    Decision.settle_due!
    assert_nil Decision.last.outcome
  end

  test "logging never breaks the action it records" do
    assert_nil Decision.record!("memory.write", subject: @review, user: @user, team: @team, summary: "")
    assert_raises(KeyError) { Decision.record!("nope", subject: @review, user: @user, team: @team, summary: "x") }
  end

  test "prune drops settled decisions past retention, never open ones" do
    old = Decision.record!("hunch.prepare", subject: @review, user: @user, team: @team, summary: "old")
    old.update!(decided_at: 100.days.ago, outcome: :expired)
    open = Decision.record!("hunch.prepare", subject: @review, user: @user, team: @team, summary: "open")
    open.update!(decided_at: 100.days.ago)

    Decision.prune!
    assert_equal [ open ], Decision.all.to_a
  end

  test "a hunch is logged as prepared work and settles with its outcome" do
    hunch = ->(title) { Hunch.create!(user: @user, team: @team, title: title, body: "Body", why_now: "Soon", conversation: @review) }
    used, dismissed, stale = hunch.("Used"), hunch.("Dismissed"), hunch.("Stale")
    assert Decision.where(kind: "hunch.prepare").all?(&:prepare?)

    used.use!
    dismissed.dismiss!("not now")
    stale.update_column(:created_at, 20.days.ago)
    Hunch.expire_stale!

    outcomes = [ used, dismissed, stale ].map { Decision.about(it).sole.outcome }
    assert_equal %w[accepted_unchanged rejected expired], outcomes
  end

  test "a workflow gate is a proposal that approve, request changes or reject settles" do
    run = @team.workflow_runs.create!(conversation: @user.conversations.create!(team: @team, title: "Release"))
    task = run.tasks.create!(name: "Draft notes", gate: :approval, status: :running, position: 0)

    task.awaiting_approval!
    assert Decision.about(task).sole.proposed?

    task.update!(status: :running)
    assert_equal "accepted_edited", Decision.about(task).sole.outcome

    task.awaiting_approval!
    task.update!(status: :rejected)
    assert_equal %w[accepted_edited rejected], Decision.about(task).order(:id).pluck(:outcome)
  end

  test "a proposed skill settles when enabled, or rejected when deleted" do
    conversation = @user.conversations.create!(team: @team)
    md = "---\nname: x\ndescription: weekly report\n---\n\nDo it."
    Agent::SkillManager.propose(conversation, "slug" => "weekly-report", "content" => md)
    skill = @team.skills.find_by!(slug: "weekly-report")
    decision = Decision.about(skill).sole
    assert decision.proposed?
    assert_equal conversation, decision.conversation

    skill.update!(enabled: true)
    assert_equal "accepted_unchanged", decision.reload.outcome

    other = @user.conversations.create!(team: @team)
    Agent::SkillManager.propose(other, "slug" => "standup", "content" => md)
    standup = @team.skills.find_by!(slug: "standup")
    standup.destroy!
    assert_equal "rejected", Decision.about(standup).sole.outcome
  end

  test "undo reverses each kind of review write and marks it undone" do
    created = review_write("uses vim")
    Decision.sole.undo!
    assert_not UserMemory.exists?(created.id)

    kept = UserMemory.create!(user: @user, team: @team, content: "lives in Paris", kind: :fact, confidence: :high)
    kept.changed_by(:review, reason: "moved").update!(content: "lives in Lyon", confidence: :low)
    Decision.order(:id).last.undo!
    kept.reload
    assert_equal "lives in Paris", kept.content
    assert_equal "high", kept.confidence

    kept.changed_by(:review, reason: "stale").destroy!
    Decision.order(:id).last.undo!
    restored = UserMemory.for(@user, @team).sole
    assert_equal "lives in Paris", restored.content

    assert Decision.where(kind: "memory.write").all?(&:outcome_undone?)
    assert_equal "user", restored.memory_changes.first.actor
  end

  test "undo refuses an older change the memory has moved past, and changes nothing" do
    memory = review_write("uses vim")
    memory.changed_by(:review, reason: "newer").update!(content: "uses neovim")
    older = Decision.order(:id).first

    error = assert_raises(Decision::CannotUndo) { older.undo! }
    assert_match "undo the latest change first", error.message
    assert_nil older.reload.outcome
    assert_equal "uses neovim", memory.reload.content
  end

  test "a second undo from a stale copy is refused, so a forgotten memory is restored once" do
    review_write("uses vim").tap { it.changed_by(:review, reason: "stale").destroy! }
    first, stale = Decision.order(:id).last, Decision.order(:id).last

    first.undo!
    assert_raises(Decision::CannotUndo) { stale.undo! }
    assert_equal 1, UserMemory.for(@user, @team).count
  end

  test "undo rechecks the memory's history at write time, not from a stale copy" do
    memory = review_write("uses vim")
    change = MemoryChange.sole.tap(&:user_memory)
    UserMemory.find(memory.id).edit_by_user(content: "uses neovim")

    assert_raises(Decision::CannotUndo) { Decision.about(change).sole.undo! }
    assert_equal "uses neovim", memory.reload.content
  end

  test "a memory deleted after undo loaded it is refused as gone, not a not-found error" do
    memory = review_write("uses vim")
    change = MemoryChange.sole.tap(&:user_memory)
    UserMemory.where(id: memory.id).delete_all

    error = assert_raises(Decision::CannotUndo) { change.undo! }
    assert_match I18n.t("decisions.undo.gone"), error.message
  end

  test "undo is only offered while the window is open" do
    review_write
    decision = Decision.sole
    assert decision.undoable?
    assert_equal [ decision ], Decision.undoable.to_a

    decision.update!(undo_until: 1.minute.ago)
    assert_not decision.undoable?
    assert_raises(Decision::CannotUndo) { decision.undo! }
  end

  def suggest(op, memory: nil, attrs: nil, changes: nil)
    Decision.record!("memory.write", status: :proposed, subject: memory || @review, user: @user, team: @team, summary: "s",
                     params: { "op" => op, "memory_id" => memory&.id, "change_id" => memory&.memory_changes&.pick(:id),
                               "attrs" => attrs, "changes" => changes }.compact)
  end

  test "applying a suggestion makes the change as the user's and counts as kept" do
    Autonomy.create!(user: @user, team: @team, kind: "memory.write", level: :propose)
    suggest("created", attrs: { "content" => "likes tea", "kind" => "preference" }).apply!

    memory = UserMemory.for(@user, @team).sole
    assert_equal "likes tea", memory.content
    assert_equal "user", memory.memory_changes.sole.actor
    assert_equal "accepted_unchanged", Decision.suggested.unscope(where: :outcome).sole.outcome
    assert_equal 1, Autonomy.for(@user, @team).sole.streak
  end

  test "a suggestion for a memory edited since, or already answered, is refused and changes nothing" do
    memory = UserMemory.create!(user: @user, team: @team, content: "lives in Paris", kind: :fact)
    stale = suggest("updated", memory: memory, changes: { "content" => [ "lives in Paris", "lives in Lyon" ] })
    travel 1.minute do
      memory.edit_by_user(content: "lives in Rome")
    end

    assert_raises(Decision::CannotApply) { stale.apply! }
    assert_equal "lives in Rome", memory.reload.content

    dismissed = suggest("forgotten", memory: memory)
    dismissed.dismiss!
    assert_equal "rejected", dismissed.reload.outcome
    assert_raises(Decision::CannotApply) { dismissed.apply! }
    assert UserMemory.exists?(memory.id)
  end

  test "a suggestion left past its window expires" do
    decision = suggest("forgotten", memory: UserMemory.create!(user: @user, team: @team, content: "x", kind: :fact))
    travel 2.days do
      assert_not decision.suggestion_open?
      Decision.settle_due!
    end
    assert_equal "expired", decision.reload.outcome
  end

  test "applying a pause suggestion pauses the direction; one already paused is refused" do
    direction = Direction.create!(user: @user, team: @team, title: "Payments")
    suggestion = Decision.record!("direction.pause", status: :proposed, subject: direction, user: @user, team: @team,
                                  summary: "Pause", params: { "op" => "pause", "direction_id" => direction.id })

    suggestion.apply!
    assert direction.reload.paused?
    assert_equal 1, Autonomy.for(@user, @team).find_by(kind: "direction.pause").streak

    again = Decision.record!("direction.pause", status: :proposed, subject: direction, user: @user, team: @team,
                             summary: "Pause", params: { "op" => "pause", "direction_id" => direction.id })
    assert_raises(Decision::CannotApply) { again.apply! }
  end

  test "resuming a direction yourself inside the window undoes Metis's pause" do
    Autonomy.create!(user: @user, team: @team, kind: "direction.pause", level: :act_with_undo)
    direction = Direction.create!(user: @user, team: @team, title: "Payments", status: :paused)
    decision = Decision.record!("direction.pause", subject: direction, user: @user, team: @team, summary: "Paused")

    direction.update!(status: :active)

    assert_equal "undone", decision.reload.outcome
    assert_equal "propose", Autonomy.for(@user, @team).find_by(kind: "direction.pause").level
  end

  test "undoing a pause of a direction deleted since says it's gone, not a not-found error" do
    Autonomy.create!(user: @user, team: @team, kind: "direction.pause", level: :act_with_undo)
    direction = Direction.create!(user: @user, team: @team, title: "Payments", status: :paused)
    decision = Decision.record!("direction.pause", subject: direction, user: @user, team: @team, summary: "Paused")
    direction.destroy!

    error = assert_raises(Decision::CannotUndo) { decision.reload.undo! }
    assert_match "gone", error.message
  end

  def tidy_suggestion(hunch)
    Decision.record!("hunch.dismiss", status: :proposed, subject: hunch, user: @user, team: @team, summary: "Set aside",
                     rationale: "Done already", params: { "op" => "dismiss", "hunch_id" => hunch.id })
  end

  test "applying a set-aside suggestion takes the hunch off the list as expired, not rejected" do
    hunch = Hunch.create!(user: @user, team: @team, title: "t", body: "b", evidence: [])
    tidy_suggestion(hunch).apply!

    assert hunch.reload.set_aside?
    assert_equal "expired", Decision.where(kind: "hunch.prepare").about(hunch).sole.outcome
    assert_raises(Decision::CannotApply) { tidy_suggestion(hunch).apply! }
  end

  test "the user dismissing a hunch settles the hunch's own decision, not Metis's open suggestion about it" do
    hunch = Hunch.create!(user: @user, team: @team, title: "t", body: "b", evidence: [])
    suggestion = tidy_suggestion(hunch)

    hunch.dismiss!("Not relevant")

    assert_equal "rejected", Decision.where(kind: "hunch.prepare").about(hunch).sole.outcome
    assert_nil suggestion.reload.outcome
  end
end
