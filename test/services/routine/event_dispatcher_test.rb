require "test_helper"

class Routine
  class EventDispatcherTest < ActiveSupport::TestCase
    include ActiveJob::TestHelper

    setup do
      @user = User.create!(email: "ed-#{SecureRandom.hex(4)}@example.com", password: "password123")
      @team = @user.personal_team
    end

    def event(type, payload = {})
      WebhookEvent.new(team: @team, provider: :github, event_type: type, payload: payload)
    end

    def webhook_routine(**attrs)
      @team.routines.create!({
        user: @user, name: "R-#{SecureRandom.hex(2)}", prompt: "hi",
        trigger_source: :webhook, event_type: "pull_request.*", enabled: true
      }.merge(attrs))
    end

    test "fires every enabled matching routine" do
      webhook_routine(name: "A")
      webhook_routine(name: "B")
      webhook_routine(name: "Nope", event_type: "issues.opened")

      assert_difference -> { @team.conversations.count }, 2 do
        Routine::EventDispatcher.dispatch(event("pull_request.opened"))
      end
    end

    test "the fired conversation's prompt carries the event data" do
      webhook_routine(prompt: "Handle {{event_type}}")
      Routine::EventDispatcher.dispatch(event("pull_request.opened"))
      message = @team.conversations.last.messages.order(:id).first
      assert_equal "Handle pull_request.opened", message.content
    end

    test "skips a routine inside its cooldown" do
      routine = webhook_routine(trigger_config: { "cooldown_seconds" => 300 })
      routine.update_column(:last_run_at, 1.minute.ago)

      assert_no_difference -> { @team.conversations.count } do
        Routine::EventDispatcher.dispatch(event("pull_request.opened"))
      end
    end

    test "a cooldown applies per pull request, not across the routine" do
      webhook_routine(trigger_config: { "cooldown_seconds" => 300 })
      pr = ->(number) { event("pull_request.opened", "repository" => { "full_name" => "acme/app" }, "number" => number) }

      assert_difference -> { @team.conversations.count }, 2 do
        Routine::EventDispatcher.dispatch(pr.(1))
        Routine::EventDispatcher.dispatch(pr.(2))
      end
      assert_no_difference -> { @team.conversations.count } do
        Routine::EventDispatcher.dispatch(pr.(1))
      end
    end

    test "honors trigger_config conditions on the payload" do
      webhook_routine(trigger_config: { "conditions" => { "action" => "opened" } })

      assert_no_difference -> { @team.conversations.count } do
        Routine::EventDispatcher.dispatch(event("pull_request.opened", "action" => "closed"))
      end
      assert_difference -> { @team.conversations.count }, 1 do
        Routine::EventDispatcher.dispatch(event("pull_request.opened", "action" => "opened"))
      end
    end

    test "condition operators: contains, not and present" do
      webhook_routine(event_type: "issue_comment.created", trigger_config: { "conditions" => {
        "comment.body" => { "contains" => "@metis" },
        "sender.type" => { "not" => "Bot" },
        "issue.pull_request" => { "present" => true }
      } })
      comment = ->(body, sender: "User", pr: { "url" => "x" }) {
        event("issue_comment.created", "comment" => { "body" => body }, "sender" => { "type" => sender }, "issue" => { "pull_request" => pr }.compact)
      }

      assert_no_difference -> { @team.conversations.count } do
        Routine::EventDispatcher.dispatch(comment.("looks good"))
        Routine::EventDispatcher.dispatch(comment.("@metis review", sender: "Bot"))
        Routine::EventDispatcher.dispatch(comment.("@metis review", pr: nil))
      end
      assert_difference -> { @team.conversations.count }, 1 do
        Routine::EventDispatcher.dispatch(comment.("@Metis please review"))
      end
    end

    test "an object value without operators still means equality, and present counts false" do
      webhook_routine(trigger_config: { "conditions" => {
        "pull_request.base" => { "ref" => "main" }, "pull_request.draft" => { "present" => true }
      } })
      pr = ->(base, draft) { event("pull_request.opened", "pull_request" => { "base" => base, "draft" => draft }) }

      assert_no_difference -> { @team.conversations.count } do
        Routine::EventDispatcher.dispatch(pr.({ "ref" => "dev" }, false))
        Routine::EventDispatcher.dispatch(pr.({ "ref" => "main" }, nil))
      end
      assert_difference -> { @team.conversations.count }, 1 do
        Routine::EventDispatcher.dispatch(pr.({ "ref" => "main" }, false))
      end
    end

    test "a non-boolean present operand never matches" do
      webhook_routine(trigger_config: { "conditions" => { "action" => { "present" => "true" } } })

      assert_no_difference -> { @team.conversations.count } do
        Routine::EventDispatcher.dispatch(event("pull_request.opened", "action" => "opened"))
        Routine::EventDispatcher.dispatch(event("pull_request.opened"))
      end
    end

    test "an unknown condition operator never fires" do
      webhook_routine(trigger_config: { "conditions" => { "action" => { "matches" => "opened" } } })

      assert_no_difference -> { @team.conversations.count } do
        Routine::EventDispatcher.dispatch(event("pull_request.opened", "action" => "opened"))
      end
    end

    test "an ignored comment doesn't start the cooldown for a real request on the same PR" do
      webhook_routine(event_type: "issue_comment.created", trigger_config: {
        "cooldown_seconds" => 300, "conditions" => { "comment.body" => { "contains" => "@metis" } }
      })
      comment = ->(body) { event("issue_comment.created", "repository" => { "full_name" => "acme/app" }, "issue" => { "number" => 7 }, "comment" => { "body" => body }) }

      assert_difference -> { @team.conversations.count }, 1 do
        Routine::EventDispatcher.dispatch(comment.("CI passed"))
        Routine::EventDispatcher.dispatch(comment.("@metis review"))
      end
    end

    test "a saved webhook event enqueues the dispatch job" do
      assert_enqueued_with(job: RoutineDispatchJob) do
        WebhookEvent.create!(team: @team, provider: :github, event_type: "push", payload: {})
      end
    end
  end
end
