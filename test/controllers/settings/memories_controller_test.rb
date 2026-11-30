require "test_helper"

class Settings::MemoriesControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(email: "smc-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @team = @user.personal_team
    sign_in @user
  end

  def memory(**attrs)
    UserMemory.create!({ user: @user, team: @team, content: "prefers short answers", kind: :preference }.merge(attrs))
  end

  test "index lists memories one per row with kind tabs and provenance" do
    memory
    memory(content: "no em dashes", kind: :correction, source: :stated, confidence: :high)
    get memories_path

    assert_response :success
    assert_select ".memory-tabs .board-chip[data-key='preference']", text: /Preferences\s+1/
    assert_select ".memory-tabs .board-chip[data-key='goal'][hidden]"
    assert_select ".memory-tabs .board-chip[data-key='review']", text: /Needs review\s+1/
    assert_select ".memory-row.is-inferred .memory-meta", text: /Preference · guessed, low/
    assert_select ".memory-row:not(.is-inferred) .memory-meta", text: /Correction · you said/
  end

  test "a review change offers Undo while its window is open, and undoing restores the memory" do
    item = memory(content: "lives in Paris")
    item.changed_by(:review, reason: "moved").update!(content: "lives in Lyon")
    decision = Decision.sole

    get memories_path
    assert_select ".memory-change form[action=?]", undo_decision_path(decision)

    post undo_decision_path(decision)
    assert_equal "lives in Paris", item.reload.content

    get memories_path
    assert_select ".memory-change-undo", count: 0
  end

  test "index empty state" do
    get memories_path
    assert_select ".pane-empty"
  end

  test "update edits content" do
    m = memory
    patch memory_path(m), params: { user_memory: { content: "prefers very short answers" } }
    assert_equal "prefers very short answers", m.reload.content
  end

  test "an edited row comes back with its new revision" do
    m = memory
    patch memory_path(m), params: { user_memory: { content: "prefers very short answers" } }, as: :turbo_stream
    assert_select ".memory-meta", text: /2 changes/
    assert_select ".memory-change .memory-change-gone", text: "prefers short answers"
  end

  test "confirm makes an inference stated (turbo_stream)" do
    m = memory
    patch confirm_memory_path(m), as: :turbo_stream
    assert_response :success
    assert m.reload.source_stated?
  end

  test "destroy removes one memory (turbo_stream)" do
    m = memory
    delete memory_path(m), as: :turbo_stream
    assert_response :success
    assert_not UserMemory.exists?(m.id)
  end

  test "clear removes every memory in the current team only" do
    memory
    other = Team.create!(name: "Work #{SecureRandom.hex(2)}")
    other.memberships.create!(user: @user, role: :member)
    kept = UserMemory.create!(user: @user, team: other, content: "work fact", kind: :fact)

    delete clear_memories_path
    assert_redirected_to memories_path
    assert_equal 0, UserMemory.for(@user, @team).count
    assert UserMemory.exists?(kept.id)
  end

  test "another user's memory is not reachable" do
    stranger = User.create!(email: "x-#{SecureRandom.hex(4)}@example.com", password: "password123")
    theirs = UserMemory.create!(user: stranger, team: stranger.personal_team, content: "theirs", kind: :fact)

    delete memory_path(theirs)
    assert_response :not_found
    assert UserMemory.exists?(theirs.id)
  end

  test "editing a memory makes it the user's own words" do
    m = memory
    patch memory_path(m), params: { user_memory: { content: "prefers very short answers" } }

    m.reload
    assert m.source_stated?
    assert m.confidence_high?
    assert m.edited_by_user_at
  end

  test "deleting records the kind, not the text, for the review" do
    m = memory(kind: :fact)
    delete memory_path(m)

    deletions = @team.memberships.find_by!(user: @user).memory_deletions
    assert_equal [ "fact" ], deletions.map { |d| d["kind"] }
    assert_not deletions.first.key?("content")
  end

  test "index shows the review status and weekly corrections" do
    memory
    get memories_path

    assert_select ".memory-status", text: /First review runs tonight/
    assert_select ".memory-status", text: /Corrections: 0 this week, 0 last week/
  end

  test "each memory shows its revisions, and a waiting skill proposal is linked" do
    routine = MemoryReview.ensure_for(@user, @team)
    review = @user.conversations.create!(team: @team, routine: routine)
    memory(change_actor: :review, change_conversation: review, change_reason: "seen twice")
    @team.skills.create!(slug: "golf-progress", enabled: false, proposed_by: @user)
    get memories_path

    assert_select ".memory-status a[href='#{skills_path}']", text: "1 skill proposed"
    assert_select ".memory-row .memory-meta", text: /1 change/
    assert_select ".memory-row .memory-actions button[data-action='memory-row#toggleHistory'][aria-label='Show changes']"
    assert_select ".memory-row .memory-revisions[hidden] .memory-change", text: /Learned.*Nightly review.*prefers short answers.*seen twice/m
  end

  test "the user's own edits, confirms and deletes are recorded as theirs" do
    m = memory
    patch memory_path(m), params: { user_memory: { content: "prefers very short answers" } }
    patch confirm_memory_path(memory(content: "guess")), as: :turbo_stream
    delete memory_path(m), as: :turbo_stream

    changes = MemoryChange.for(@user, @team).by_user.order(:id)
    assert_equal %w[updated updated forgotten], changes.map(&:action)
    assert_equal "prefers very short answers", changes.last.before["content"]
  end

  test "a write that names no actor is still recorded, as Metis" do
    memory
    change = MemoryChange.for(@user, @team).sole
    assert change.created? && change.by_system?
  end

  test "history survives clearing every memory" do
    memory
    delete clear_memories_path
    get memories_path
    assert_select ".memory-changes summary", text: /Recently forgotten \(1\)/
    assert_select ".memory-changes .memory-change", text: /Forgot.*You.*prefers short answers/m
  end

  test "a commitment shows its due date and the user can change it" do
    m = memory(content: "send the deck", kind: :commitment, due_on: Date.new(2026, 12, 4))
    get memories_path
    assert_select ".memory-row .memory-due", text: "due Dec 04"
    assert_select ".memory-edit input[type=date][name='user_memory[due_on]'][value='2026-12-04']"
    assert_select "#user_memory_#{memory(content: "short answers").id} input[type=date]", count: 0, message: "only dated kinds get the field"

    patch memory_path(m), params: { user_memory: { content: "send the deck", due_on: "2026-12-11" } }
    assert_equal Date.new(2026, 12, 11), m.reload.due_on
    assert MemoryChange.for(@user, @team).by_user.updated.exists?
  end

  test "the review's suggestions are listed with Apply and Dismiss; applying makes the change" do
    review = @user.conversations.create!(team: @team, routine: MemoryReview.ensure_for(@user, @team))
    Autonomy.create!(user: @user, team: @team, kind: "memory.write", level: :propose)
    Agent::MemoryManager.remember(review, "content" => "likes tea", "kind" => "preference", "reason" => "said so twice")
    decision = Decision.suggested.sole

    get memories_path
    assert_select ".memory-suggestions-title", text: "The review suggests 1 change"
    assert_select ".memory-suggestion", text: /likes tea/
    assert_select ".memory-suggestion form[action=?]", dismiss_decision_path(decision)

    post apply_decision_path(decision), headers: { "HTTP_REFERER" => memories_path }

    assert_redirected_to memories_path
    assert_equal "Applied.", flash[:notice]
    assert_equal [ "likes tea" ], UserMemory.for(@user, @team).map(&:content)
    follow_redirect!
    assert_select ".memory-suggestions", count: 0
  end

  test "a suggested edit shows each field it would change before Apply" do
    memory(content: "renew the lease", kind: :commitment, due_on: Date.new(2026, 12, 3)).then do |lease|
      Autonomy.create!(user: @user, team: @team, kind: "memory.write", level: :propose)
      review = @user.conversations.create!(team: @team, routine: MemoryReview.ensure_for(@user, @team))
      Agent::MemoryManager.update(review, "id" => lease.id, "due" => "")
    end

    get memories_path
    assert_select ".memory-suggestion .decision-changes li", text: "Due on: 2026-12-03 → none"
  end
end
