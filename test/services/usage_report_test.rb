require "test_helper"

class UsageReportTest < ActiveSupport::TestCase
  setup do
    @owner = User.create!(email: "owner-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @teammate = User.create!(email: "mate-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @team = @owner.personal_team
    @chat = @team.conversations.create!(user: @owner)
  end

  def turn(conversation, cost:, sender: nil, model: "claude-opus", at: Time.current, status: :done)
    conversation.messages.create!(role: :user, content: "hi", sender: sender, streaming_status: :done, created_at: at)
    conversation.messages.create!(role: :assistant, content: "ok", cost: cost, model_key: model, input_tokens: 10,
                                  output_tokens: 5, cache_read_tokens: 100, streaming_status: status, created_at: at)
  end

  test "totals sum finished turns in the period and flag the uncosted ones" do
    turn(@chat, cost: 0.5)
    turn(@chat, cost: nil)
    turn(@chat, cost: 9, at: 8.days.ago)
    turn(@chat, cost: 9, status: :streaming)

    report = UsageReport.new(period: "7d")
    assert_in_delta 0.5, report.totals.cost
    assert_equal 2, report.totals.turns
    assert_equal 20, report.totals.input_tokens
    assert_equal 1, report.uncosted_turns
  end

  test "a turn counts against its sender, else the conversation owner" do
    turn(@chat, cost: 1, sender: @teammate)
    turn(@chat, cost: 2)

    by_user = UsageReport.new(period: "24h").by_user.to_h { |row| [ row.key, row.cost ] }
    assert_equal({ @owner.id => 2.0, @teammate.id => 1.0 }, by_user)
  end

  test "sources split chat, routine and workflow turns" do
    routine = @team.routines.create!(user: @owner, name: "Nightly", prompt: "Go", cron: "0 9 * * *")
    turn(@chat, cost: 1)
    turn(@team.conversations.create!(user: @owner, routine: routine), cost: 2)

    by_source = UsageReport.new(period: "24h").by_source.to_h { |row| [ row.key, row.cost ] }
    assert_equal({ "routine" => 2.0, "chat" => 1.0 }, by_source)
  end

  test "a workflow step counts as a workflow even when a routine started the run" do
    routine = @team.routines.create!(user: @owner, name: "Nightly", prompt: "Go", cron: "0 9 * * *")
    run_chat = @team.conversations.create!(user: @owner, routine: routine)
    WorkflowRun.insert!({ conversation_id: run_chat.id, team_id: @team.id, created_at: Time.current, updated_at: Time.current })
    turn(run_chat, cost: 3)

    assert_equal [ "workflow" ], UsageReport.new(period: "24h").by_source.map(&:key)
  end

  test "a team report leaves other teams out; days cover the period" do
    other = @teammate.personal_team.conversations.create!(user: @teammate)
    turn(@chat, cost: 1)
    turn(other, cost: 5)

    report = UsageReport.new(period: "7d", team: @team)
    assert_in_delta 1.0, report.totals.cost
    assert_equal 8, report.by_day.size
    assert_in_delta 1.0, report.by_day.last.cost
  end

  test "every section of a report shares one cutoff" do
    turn(@chat, cost: 1, at: 1.minute.from_now)
    report = UsageReport.new(period: "24h")

    travel 25.hours do
      assert_equal 1, report.totals.turns
      assert_equal [ @owner.id ], report.by_user.map(&:key)
    end
  end

  test "a viewer's report leaves out teammates' personal conversations" do
    @team.memberships.create!(user: @teammate, role: :member)
    turn(@chat, cost: 1)
    turn(@team.conversations.create!(user: @teammate), cost: 5, model: "private-model")
    turn(@team.conversations.create!(user: @teammate, visibility: :team), cost: 2)

    report = UsageReport.new(period: "7d", team: @team, viewer: @owner)
    assert_in_delta 3.0, report.totals.cost
    assert_in_delta 3.0, report.by_day.last.cost
    assert_equal({ @teammate.id => 2.0, @owner.id => 1.0 }, report.by_user.to_h { |row| [ row.key, row.cost ] })
    assert_equal [ "claude-opus" ], report.by_model.map(&:key)
    assert_in_delta 8.0, UsageReport.new(period: "7d", team: @team).totals.cost
  end

  test "a fork's copied history is not counted again, its own turns are" do
    source = turn(@chat, cost: 1)
    fork = Agent::ConversationForker.new(source, by: @owner).call

    report = UsageReport.new(period: "7d")
    assert_equal 1, report.totals.turns
    assert_equal 0, report.uncosted_turns

    turn(fork, cost: 2)
    @chat.destroy!
    report = UsageReport.new(period: "7d")
    assert_equal 1, report.totals.turns
    assert_in_delta 2.0, report.totals.cost
  end

  test "deleting a routine keeps its past turns under routines" do
    routine = @team.routines.create!(user: @owner, name: "Nightly", prompt: "Go", cron: "0 9 * * *")
    turn(routine.fire!.tap { |chat| chat.messages.inflight.destroy_all }, cost: 2)
    routine.destroy!

    assert_equal [ "routine" ], UsageReport.new(period: "24h").by_source.map(&:key)
  end

  test "a delegated step's report line is not a turn" do
    turn(@chat, cost: 1)
    @chat.messages.create!(role: :assistant, content: "Done", streaming_status: :done, kind: :local_report)

    report = UsageReport.new(period: "24h")
    assert_equal 1, report.totals.turns
    assert_equal 0, report.uncosted_turns
  end
end
