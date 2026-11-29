require "test_helper"

class PrepareDueCommitmentsJobTest < ActiveJob::TestCase
  setup do
    @user = User.create!(email: "due-#{SecureRandom.hex(4)}@example.com", password: "password123", timezone: "UTC")
    @team = @user.personal_team
    @routine = Foresight.ensure_for(@user, @team)
    @memory = UserMemory.create!(user: @user, team: @team, content: "send the deck", kind: :commitment, due_on: Date.new(2026, 12, 4))
  end

  def run_at(time) = travel_to(time) { PrepareDueCommitmentsJob.perform_now }
  def runs = @routine.conversations.count

  test "fires Foresight once, focused on a commitment due tomorrow, from 8am" do
    run_at Time.utc(2026, 12, 3, 7)
    assert_equal 0, runs, "not before 8am"

    run_at Time.utc(2026, 12, 3, 9)
    assert_equal 1, runs
    assert_match "memory ##{@memory.id}", @routine.conversations.last.messages.user.first.content
    assert_equal @memory.due_on, @memory.reload.prepared_for_due_on

    run_at Time.utc(2026, 12, 3, 10)
    assert_equal 1, runs, "once per due date"
  end

  test "moving the due date makes it eligible again" do
    run_at Time.utc(2026, 12, 3, 9)
    @memory.update!(due_on: Date.new(2026, 12, 11))

    run_at Time.utc(2026, 12, 10, 9)
    assert_equal 2, runs
  end

  test "not too early, and not in the night of the routine's zone" do
    run_at Time.utc(2026, 12, 1, 9)
    assert_equal 0, runs, "three days out"

    @routine.update!(timezone: "America/Los_Angeles")
    run_at Time.utc(2026, 12, 3, 9)
    assert_equal 0, runs, "1am in Los Angeles"
  end

  test "skips a paused Foresight, and a commitment that already has a ready hunch" do
    @routine.update!(enabled: false)
    run_at Time.utc(2026, 12, 3, 9)
    assert_equal 0, runs
    assert_nil @memory.reload.prepared_for_due_on, "a resumed Foresight can still prepare it"

    @routine.update!(enabled: true)
    Hunch.create!(user: @user, team: @team, title: "Deck", body: "b", source_memory: @memory,
                  evidence: [ { "url" => "https://example.com" } ])
    run_at Time.utc(2026, 12, 3, 9)
    assert_equal 0, runs
  end

  test "a spent budget skips it without retrying" do
    config = Rails.configuration.x.agent
    original = config.unattended_daily_runs
    config.unattended_daily_runs = 0
    run_at Time.utc(2026, 12, 3, 9)
    assert_equal 0, runs
    assert_equal @memory.due_on, @memory.reload.prepared_for_due_on
  ensure
    config.unattended_daily_runs = original if config
  end

  test "a first dated commitment creates Foresight, so it gets prepared" do
    user = User.create!(email: "due2-#{SecureRandom.hex(4)}@example.com", password: "password123", timezone: "UTC")
    team = user.personal_team
    assert_nil Foresight.routine_for(user, team)

    UserMemory.create!(user: user, team: team, content: "file taxes", kind: :commitment, due_on: Date.new(2026, 12, 4))
    routine = Foresight.routine_for(user, team)
    assert routine&.enabled?

    run_at Time.utc(2026, 12, 3, 9)
    assert_equal 1, routine.conversations.count
  end

  test "dating a memory doesn't resume a paused Foresight" do
    @routine.update!(enabled: false)
    UserMemory.create!(user: @user, team: @team, content: "renew passport", kind: :goal, due_on: Date.new(2026, 12, 20))
    assert_not @routine.reload.enabled?
  end
end
