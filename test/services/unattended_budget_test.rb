require "test_helper"

class UnattendedBudgetTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = User.create!(email: "budget-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @routine = @user.personal_team.routines.create!(user: @user, name: "Nightly", prompt: "Go", cron: "0 9 * * *")
  end

  def with_limits(runs:, cost:)
    config = Rails.application.config.x.agent
    original = [ config.unattended_daily_runs, config.unattended_daily_cost ]
    config.unattended_daily_runs, config.unattended_daily_cost = runs, cost
    yield
  ensure
    config.unattended_daily_runs, config.unattended_daily_cost = original
  end

  test "a fire past the daily run limit is refused before its conversation exists" do
    with_limits(runs: 1, cost: 100) do
      @routine.fire!
      error = assert_raises(UnattendedBudget::Exceeded) { @routine.fire! }
      assert_match "1 unattended runs", error.message
    end
    assert_equal 1, @user.conversations.routines.count
  end

  test "a fire past the daily cost limit is refused" do
    with_limits(runs: 100, cost: 1) do
      @routine.fire!.messages.where(role: :assistant).update_all(cost: 1.5)
      assert_raises(UnattendedBudget::Exceeded) { @routine.fire! }
    end
  end

  test "runs older than the window don't count; chats never do" do
    with_limits(runs: 1, cost: 100) do
      @routine.fire!.update_columns(created_at: 25.hours.ago)
      @user.conversations.create!
      assert_nothing_raised { UnattendedBudget.new(@user).check! }
    end
  end

  test "the deployment setting overrides the env default, live" do
    with_limits(runs: 100, cost: 100) do
      DeploymentSetting.current.update!(unattended_daily_runs: 1)
      @routine.fire!
      assert_raises(UnattendedBudget::Exceeded) { @routine.fire! }

      DeploymentSetting.current.update!(unattended_daily_runs: nil)
      assert_nothing_raised { UnattendedBudget.new(@user).check! }
    end
  end

  test "a refused fire is recorded" do
    with_limits(runs: 100, cost: 0) do
      assert_raises(UnattendedBudget::Exceeded) { @routine.fire! }
    end

    assert_equal 1, @user.budget_refusals.count
  end

  test "prune! drops refusals past retention without a new one" do
    stale = @user.budget_refusals.create!(created_at: 31.days.ago)
    recent = @user.budget_refusals.create!(created_at: 29.days.ago)
    BudgetRefusal.prune!

    assert_not BudgetRefusal.exists?(stale.id)
    assert BudgetRefusal.exists?(recent.id)
  end

  test "spend at exactly 80% warns, for a saved limit and the env default" do
    @routine.fire!.messages.where(role: :assistant).update_all(cost: 0.08)
    with_limits(runs: 100, cost: 0.1) do
      assert_equal :warn, UnattendedBudget.new(@user).level
      assert_equal :warn, UnattendedBudget.active.find { |budget| budget.user == @user }.level
    end

    DeploymentSetting.current.update!(unattended_daily_runs: 100, unattended_daily_cost: "0.10")
    assert_equal :warn, UnattendedBudget.new(@user).level
  end

  test "deleting the routine doesn't reset the budget" do
    with_limits(runs: 1, cost: 100) do
      @routine.fire!.messages.where(role: :assistant).update_all(cost: 0.5)
      @routine.destroy!

      [ UnattendedBudget.new(@user), UnattendedBudget.active.find { |budget| budget.user == @user } ].each do |budget|
        assert_equal [ 1, 0.5 ], [ budget.runs, budget.cost ]
      end
      assert_raises(UnattendedBudget::Exceeded) { UnattendedBudget.new(@user).check! }
    end
  end

  test "a person's follow-up in a routine chat isn't unattended spend" do
    conversation = @routine.fire!
    conversation.messages.assistant.update_all(cost: 0.2, streaming_status: Message.streaming_statuses[:done])
    _, reply = ConversationTurn.start(conversation, content: "Go on", sender: @user)
    reply.update!(cost: 10)

    assert_equal 0.2, UnattendedBudget.new(@user).cost
    assert_equal 0.2, UnattendedBudget.active.find { |budget| budget.user == @user }.cost
  end

  test "active budgets match per-user counts, from grouped queries" do
    with_limits(runs: 100, cost: 100) do
      @routine.fire!.messages.where(role: :assistant).update_all(cost: 0.75)
      idle = User.create!(email: "idle-#{SecureRandom.hex(4)}@example.com", password: "password123")
      idle.budget_refusals.create!

      budgets = UnattendedBudget.active.index_by(&:user)
      assert_equal [ 1, 0.75, 0 ], [ budgets[@user].runs, budgets[@user].cost, budgets[@user].refusals ]
      assert_equal [ 0, 1 ], [ budgets[idle].runs, budgets[idle].refusals ]
    end
  end

  test "level warns from 80% and is over at a limit or after a refusal" do
    with_limits(runs: 5, cost: 100) do
      3.times { @routine.fire! }
      assert_equal :ok, UnattendedBudget.new(@user).level
      @routine.fire!
      assert_equal :warn, UnattendedBudget.new(@user).level
      @routine.fire!
      assert_equal :over, UnattendedBudget.new(@user).level
    end

    with_limits(runs: 100, cost: 100) do
      assert_equal :ok, UnattendedBudget.new(@user).level
      @user.budget_refusals.create!
      assert_equal :over, UnattendedBudget.new(@user).level
    end
  end

  test "a refusal from before the limits were last saved stays history, not over" do
    @user.budget_refusals.create!(created_at: 1.hour.ago)
    DeploymentSetting.current.update!(unattended_daily_runs: 100)
    budget = UnattendedBudget.active.find { |b| b.user == @user }

    assert_equal [ 1, 0, :ok ], [ budget.refusals, budget.current_refusals, budget.level ]
    @user.budget_refusals.create!
    assert_equal :over, UnattendedBudget.new(@user).level
  end

  test "an over-budget scheduled fire is skipped but still advances" do
    @routine.update_columns(next_run_at: 1.minute.ago)
    with_limits(runs: 0, cost: 100) do
      assert @routine.fire_scheduled!
    end
    assert_equal 0, @user.conversations.routines.count
    assert @routine.reload.next_run_at.future?
  end
end
