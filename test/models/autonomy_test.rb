require "test_helper"

class AutonomyTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(email: "au-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @team = @user.personal_team
  end

  def review_write(content)
    UserMemory.new(user: @user, team: @team, content: content, kind: :fact).tap { it.changed_by(:review).save! }
    Decision.order(:id).last
  end

  def autonomy(kind) = Autonomy.for(@user, @team).find_by(kind: kind)

  test "a kind with no row sits at its starting level" do
    assert_equal :act_with_undo, Autonomy.level_for(@user, @team, "memory.write")
    assert_equal :propose, Autonomy.level_for(@user, @team, "workflow.start")
    assert Autonomy.acts?(@user, @team, "memory.write")
  end

  test "an undo drops an acting kind to propose, once, and later decisions log at the new level" do
    first = review_write("uses vim")
    second = review_write("likes tea")

    first.undo!
    assert_equal "propose", autonomy("memory.write").level
    assert_not Autonomy.acts?(@user, @team, "memory.write")

    second.undo!
    assert_equal "propose", autonomy("memory.write").level

    hunch = Hunch.create!(user: @user, team: @team, title: "t", body: "b", evidence: [ { "url" => "https://example.com" } ])
    assert_equal "prepare", Decision.about(hunch).sole.level
  end

  test "kept outcomes at the current level build the streak; an edit resets it" do
    review_write("uses vim")
    review_write("likes tea")
    travel 2.days do
      Decision.settle_due!
    end
    assert_equal [ "act_with_undo", 2 ], autonomy("memory.write").values_at(:level, :streak)

    review_write("lives in Paris")
    UserMemory.find(MemoryChange.order(:id).last.user_memory_id).edit_by_user(content: "lives in Lyon")
    assert_equal 0, autonomy("memory.write").streak
  end

  test "a reject at propose resets the streak without demoting" do
    project = @team.projects.create!(name: "Metis")
    workflow = @team.workflows.create!(name: "Ship", steps: [ { "name" => "Build", "prompt" => "Build it" } ])
    action = { "kind" => "workflow.start", "workflow_id" => workflow.id, "project_id" => project.id }
    kept = Hunch.create!(user: @user, team: @team, title: "a", body: "b", evidence: [], action: action)
    kept.do_it!
    assert_equal 1, autonomy("workflow.start").streak

    Hunch.create!(user: @user, team: @team, title: "c", body: "d", evidence: [], action: action).dismiss!
    assert_equal [ "propose", 0 ], autonomy("workflow.start").values_at(:level, :streak)
  end
end
