require "test_helper"

class Settings::AutonomiesControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(email: "ac-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @team = @user.personal_team
    sign_in @user
  end

  test "the page shows each kind that climbs with its level and streak; Move up and Never answer it" do
    autonomy = Autonomy.create!(user: @user, team: @team, kind: "memory.write", level: :propose, streak: 2)

    get autonomies_path
    assert_select ".autonomy-kind", text: "Memory review"
    assert_select ".autonomy-level", text: /suggests changes/
    assert_select ".autonomy-meta", text: "2 of 5 kept in a row toward the next level."
    assert_select "form[action=?]", promote_autonomy_path(autonomy)

    post never_autonomy_path(autonomy)
    assert_redirected_to autonomies_path
    assert_equal "propose", autonomy.reload.cap

    post promote_autonomy_path(autonomy)
    assert_equal "propose", autonomy.reload.level
  end

  test "another user's levels are out of reach" do
    other = User.create!(email: "ac-o-#{SecureRandom.hex(4)}@example.com", password: "password123")
    theirs = Autonomy.create!(user: other, team: other.personal_team, kind: "memory.write", level: :propose)

    post promote_autonomy_path(theirs)
    assert_response :not_found
    assert_equal "propose", theirs.reload.level
  end

  test "the home page shows the promotion card once the streak is earned, and Yes moves the kind up" do
    autonomy = Autonomy.create!(user: @user, team: @team, kind: "memory.write", level: :propose, streak: 5)

    get root_path
    assert_select ".autonomy-card", text: /suggested 5 changes in a row/
    assert_select ".autonomy-card form[action=?] button", accept_autonomy_path(autonomy), text: "Yes"

    post accept_autonomy_path(autonomy), headers: { "HTTP_REFERER" => root_url }
    assert_equal "act_with_undo", autonomy.reload.level
    follow_redirect!
    assert_select ".autonomy-card", count: 0
  end

  test "Yes on a card whose offer has lapsed since it was shown changes nothing" do
    autonomy = Autonomy.create!(user: @user, team: @team, kind: "memory.write", level: :propose, streak: 5)
    get root_path
    assert_select ".autonomy-card"

    Autonomy.find(autonomy.id).update!(streak: 0)
    post accept_autonomy_path(autonomy), headers: { "HTTP_REFERER" => root_url }

    assert_equal "That offer no longer stands, so nothing changed.", flash[:alert]
    assert_equal "propose", autonomy.reload.level

    autonomy.update!(streak: 5, snoozed_until: 1.day.from_now)
    post accept_autonomy_path(autonomy)
    assert_equal "propose", autonomy.reload.level
  end
end
