require "test_helper"

class HunchTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(email: "h-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @team = @user.personal_team
  end

  def hunch(**attrs)
    Hunch.create!({ user: @user, team: @team, title: "Brief", body: "Body", why_now: "Soon",
                    evidence: [ { "title" => "Src", "url" => "https://example.com" } ] }.merge(attrs))
  end

  test "use records the outcome" do
    item = hunch
    item.use!
    assert item.used?
    assert item.outcome_at
  end

  test "dismiss keeps the optional reason" do
    item = hunch
    item.dismiss!("Not relevant")
    assert item.dismissed?
    assert_equal "Not relevant", item.dismiss_reason
  end

  test "expire_stale! expires only ready hunches past the TTL" do
    old = hunch(created_at: (Hunch::TTL + 1.day).ago)
    used = hunch(created_at: (Hunch::TTL + 1.day).ago, status: :used)
    fresh = hunch

    Hunch.expire_stale!
    assert old.reload.expired?
    assert used.reload.used?
    assert fresh.reload.ready?
  end

  test "prompt carries the work, why now and sources" do
    prompt = hunch.prompt
    assert_match "**Brief**", prompt
    assert_match "Soon", prompt
    assert_match "[Src](https://example.com)", prompt
  end

  test "prompt with a message quotes the hunch and ends with the message" do
    item = hunch
    quote, message = item.prompt("Summarize the source").split("\n\n(Hunch quoted for context. Use it only where my message refers to it.)\n\n")

    assert_equal item.prompt, quote.gsub(/^> /, "")
    assert quote.lines.all? { it.start_with?("> ") }
    assert_equal "Summarize the source", message
  end

  test "the Hunches badge updates live as hunches arrive and are decided" do
    stream = [ @user, @team, :sidebar ]
    item = nil
    assert_turbo_stream_broadcasts(stream, count: 1) { item = hunch }
    assert_turbo_stream_broadcasts(stream, count: 1) { item.use! }
    hunch(created_at: 20.days.ago)
    assert_turbo_stream_broadcasts(stream, count: 1) { Hunch.expire_stale! }
  end

  test "a new hunch lands on an open Ready list and on its direction" do
    direction = Direction.create!(user: @user, team: @team, title: "Renewals")
    streams = capture_turbo_stream_broadcasts([ @user, @team, :hunches ]) { hunch(direction: direction) }

    assert_equal [ "hunches_ready", "direction_#{direction.id}_hunches" ], streams.map { it["target"] }
    assert streams.all? { it["action"] == "prepend" }
  end

  def proposal(workflow_attrs = {})
    project = @team.projects.create!(name: "Metis")
    workflow = @team.workflows.create!({ name: "Ship", steps: [ { "name" => "Build", "prompt" => "Build it" } ] }.merge(workflow_attrs))
    hunch(action: { "kind" => "workflow.start", "workflow_id" => workflow.id, "project_id" => project.id, "input" => "Fix #12" })
  end

  test "do it starts the proposed workflow with the prepared input and settles the proposal as accepted" do
    item = proposal
    run = item.do_it!

    assert item.reload.used?
    assert_equal "Fix #12", run.input
    assert_equal "Fix #12\n\nBuild it", run.tasks.sole.prompt
    assert run.pending?
    decision = Decision.about(item).sole
    assert_equal [ "workflow.start", "proposed", "accepted_unchanged" ], [ decision.kind, decision.status, decision.outcome ]
  end

  test "a proposal continued in chat instead is accepted edited; dismissed is rejected" do
    edited = proposal
    edited.use!
    assert_equal "accepted_edited", Decision.about(edited).sole.outcome

    plain = hunch
    plain.use!
    assert_equal "accepted_unchanged", Decision.about(plain).sole.outcome
  end

  test "do it from two stale copies starts the run once" do
    first = proposal
    stale = Hunch.find(first.id)

    first.do_it!
    error = assert_raises(Hunch::CannotAct) { stale.do_it! }
    assert_match "already handled", error.message
    assert_equal 1, WorkflowRun.count
  end

  test "continuing a proposal in chat carries what Do it would start, input included" do
    prompt = proposal.prompt

    assert_includes prompt, "You proposed starting the workflow \"Ship\" on Metis."
    assert_includes prompt, "With this input:\n\nFix #12"
  end

  test "do it refuses a workflow since turned off, and leaves the hunch ready" do
    item = proposal(enabled: false)

    assert_raises(Hunch::CannotAct) { item.do_it! }
    assert item.reload.ready?
    assert_equal 0, WorkflowRun.count
  end

  test "Metis setting a hunch aside, and undoing that, leaves the hunch measures unchanged" do
    hunch(status: :used)
    stale = hunch(title: "Stale")
    before = Hunch.outcome_counts(Hunch.for(@user, @team))

    stale.set_aside!("Done already")
    assert_equal before, Hunch.outcome_counts(Hunch.for(@user, @team))
    assert_equal 0, Agent::MemoryReport.new(@user, @team, since: 1.day.ago).to_h[:hunches_expired]

    stale.undo!
    assert stale.reload.ready?
    assert_equal before, Hunch.outcome_counts(Hunch.for(@user, @team))
  end
end
