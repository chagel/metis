require "test_helper"

class Settings::UsageControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @superuser = User.create!(email: "super-#{SecureRandom.hex(4)}@example.com", password: "password123", superuser: true)
    @owner = User.create!(email: "owner-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @member = User.create!(email: "member-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @team = Team.create!(name: "Acme")
    @team.memberships.create!(user: @owner, role: :owner)
    @team.memberships.create!(user: @member, role: :member)
    chat = @team.conversations.create!(user: @owner)
    chat.messages.create!(role: :assistant, content: "ok", cost: 1.25, model_key: "claude-opus", streaming_status: :done)
  end

  test "a superuser sees the deployment, by team" do
    sign_in @superuser
    get usage_path(period: "30d")

    assert_response :success
    assert_select ".usage-stat-value", "$1.25"
    assert_select "td", "Acme"
  end

  test "a team admin sees their own team, and no team picker" do
    sign_in @owner
    post switch_team_path(@team)
    get usage_path

    assert_response :success
    assert_select ".usage-scope", "Acme"
    assert_select ".usage-stat-value", "$1.25"
    assert_select "select#team_id", false
  end

  test "a plain member of a shared team is turned away" do
    sign_in @member
    post switch_team_path(@team)
    get usage_path
    assert_redirected_to profile_path
  end
end
