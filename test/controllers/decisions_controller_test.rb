require "test_helper"

class DecisionsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(email: "dc-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @team = @user.personal_team
    sign_in @user
  end

  def hunch(**attrs)
    Hunch.create!({ user: @user, team: @team, title: "Draft reply", body: "Hi Acme,",
                    evidence: [ { "url" => "https://example.com" } ] }.merge(attrs))
  end

  def review_write(content = "prefers short answers")
    UserMemory.new(user: @user, team: @team, content: content, kind: :fact).tap do
      it.changed_by(:review, reason: "said so").save!
    end
  end

  test "activity lists what Metis did for this user, newest first, with outcomes" do
    kept = hunch(title: "Draft reply")
    kept.use!
    hunch(title: "Newer brief")
    other = User.create!(email: "dc-o-#{SecureRandom.hex(4)}@example.com", password: "password123")
    Hunch.create!(user: other, team: other.personal_team, title: "Theirs", body: "x")

    get decisions_path
    assert_response :success
    assert_equal [ "Newer brief", "Draft reply" ], css_select(".decision .hunch-title").map { it.text.strip }
    assert_select ".decision", text: /Kept/
    assert_select ".hunches-sub", text: /1 kept/
    assert_select ".convo-tab.on[href=?]", decisions_path
    assert_select ".prnav-item.on[href=?]", hunches_path
  end

  test "activity pages older decisions behind an Older link" do
    conversation = @user.conversations.create!(team: @team)
    (DecisionsController::PAGE_SIZE + 1).times do |i|
      Decision.record!("hunch.prepare", subject: conversation, user: @user, team: @team, summary: "Brief #{i}")
    end

    get decisions_path
    assert_select ".decision", count: DecisionsController::PAGE_SIZE
    assert_select "a.hunch-older[href=?]", decisions_path(page: 2)

    get decisions_path(page: 2)
    assert_select ".decision", count: 1
    assert_select "a.hunch-older", count: 0
  end

  test "activity says so when Metis hasn't done anything yet" do
    get decisions_path
    assert_select ".sharing-empty-title", text: "Nothing yet"
  end

  test "undo reverses an open review write and marks it undone" do
    memory = review_write
    decision = Decision.sole

    get decisions_path
    assert_select "form[action=?]", undo_decision_path(decision)

    post undo_decision_path(decision)
    assert_redirected_to decisions_path
    assert_not UserMemory.exists?(memory.id)
    assert decision.reload.outcome_undone?
  end

  test "undo refuses once the window has passed, or another user's decision" do
    review_write
    decision = Decision.sole
    decision.update!(undo_until: 1.minute.ago)
    post undo_decision_path(decision)
    assert_equal "This can no longer be undone.", flash[:alert]

    other = User.create!(email: "dc-o-#{SecureRandom.hex(4)}@example.com", password: "password123")
    theirs = Decision.record!("memory.write", subject: decision, user: other, team: other.personal_team, summary: "x")
    post undo_decision_path(theirs)
    assert_response :not_found
  end

  test "Activity offers Apply and Dismiss on an open suggestion; dismissing answers it" do
    decision = Decision.record!("memory.write", status: :proposed, subject: @user.conversations.create!(team: @team),
                                user: @user, team: @team, summary: "Learned: likes tea",
                                params: { "op" => "created", "attrs" => { "content" => "likes tea", "kind" => "preference" } })

    get decisions_path
    assert_select "#decision_#{decision.id} form[action=?]", apply_decision_path(decision)

    post dismiss_decision_path(decision)

    assert_redirected_to decisions_path
    assert_equal "rejected", decision.reload.outcome
    assert_empty UserMemory.for(@user, @team)
  end

  test "Activity says when an undo moved the kind back a level" do
    review_write
    decision = Decision.sole

    post undo_decision_path(decision)
    get decisions_path

    assert_select "#decision_#{decision.id} .decision-moved", text: "Moved back to Proposed after you undid this."
  end
end
