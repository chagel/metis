require "test_helper"
require Rails.root.join("db/migrate/20261130030000_backfill_decisions_on_current_schema")

class BackfillDecisionsTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(email: "bf-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @team = @user.personal_team
  end

  def backfill = BackfillDecisionsOnCurrentSchema.new.tap { it.verbose = false }.up

  test "logs past hunches, review writes and gates with the outcomes they show, once" do
    used = Hunch.create!(user: @user, team: @team, title: "Used", body: "x", created_at: 3.days.ago)
    used.use!
    old = travel_to(5.days.ago) { UserMemory.new(user: @user, team: @team, content: "uses vim", kind: :fact).tap { it.changed_by(:review).save! } }
    travel_to(5.days.ago + 2.hours) { old.edit_by_user(content: "uses neovim"); old.save! }
    run = @team.workflow_runs.create!(conversation: @user.conversations.create!(team: @team))
    gate = run.tasks.create!(name: "Draft", gate: :approval, status: :completed, decided_at: 1.day.ago, position: 0)
    Decision.delete_all

    backfill
    backfill

    assert_equal 3, Decision.count
    assert_equal "accepted_unchanged", Decision.about(used).sole.outcome
    write = Decision.where(kind: "memory.write").sole
    assert_equal "accepted_edited", write.outcome
    assert_in_delta 5.days.ago, write.decided_at, 60
    assert_equal "accepted_unchanged", Decision.about(gate).sole.outcome
  end

  test "an edit made inside a still-open window settles the write now, not as kept later" do
    memory = travel_to(3.hours.ago) { UserMemory.new(user: @user, team: @team, content: "uses vim", kind: :fact).tap { it.changed_by(:review).save! } }
    travel_to(1.hour.ago) { memory.edit_by_user(content: "uses neovim"); memory.save! }
    untouched = travel_to(2.hours.ago) { UserMemory.new(user: @user, team: @team, content: "likes tea", kind: :fact).tap { it.changed_by(:review).save! } }
    Decision.delete_all

    backfill

    assert_equal "accepted_edited", Decision.about(memory.memory_changes.by_review.sole).sole.outcome
    assert_nil Decision.about(untouched.memory_changes.sole).sole.outcome
  end
end
