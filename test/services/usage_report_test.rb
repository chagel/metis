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
end
