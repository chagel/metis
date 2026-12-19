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
    assert_select ".skills-tab.is-active", "Usage"
    assert_select ".skills-tab[href='#{limits_path}']", "Limits"
    assert_select "form[action='#{limits_path}']", false
  end

  test "a team admin sees their own team, and no team picker" do
    sign_in @owner
    post switch_team_path(@team)
    get usage_path

    assert_response :success
    assert_select ".usage-scope", "Acme"
    assert_select ".usage-stat-value", "$1.25"
    assert_select "select#team_id", false
    assert_select ".skills-tab", false
  end

  test "each day shows its tokens, even without a cost" do
    @team.conversations.create!(user: @owner).messages.create!(
      role: :assistant, content: "ok", input_tokens: 1530, output_tokens: 940, cache_read_tokens: 272_000, streaming_status: :done
    )
    sign_in @superuser
    get usage_path

    title = css_select(".usage-day").last["title"]
    assert_includes title, "Input tokens: 1.5k"
    assert_includes title, "Output tokens: 940"
    assert_includes title, "Cache-read tokens: 272k"
  end

  test "a team admin's report leaves out a teammate's personal chat; a superuser's doesn't" do
    chat = @team.conversations.create!(user: @member)
    chat.messages.create!(role: :assistant, content: "ok", cost: 4, model_key: "private-model", streaming_status: :done)

    sign_in @owner
    post switch_team_path(@team)
    get usage_path
    assert_select ".usage-stat-value", "$1.25"
    assert_select "td", text: @member.email, count: 0
    assert_select "td", text: "private-model", count: 0
    assert_select ".form-hint", I18n.t("settings.usage.show.personal_excluded")

    sign_in @superuser
    get usage_path(team_id: @team.id)
    assert_select ".usage-stat-value", "$5.25"
    assert_select ".form-hint", text: I18n.t("settings.usage.show.personal_excluded"), count: 0
  end

  test "a plain member of a shared team is turned away" do
    sign_in @member
    post switch_team_path(@team)
    get usage_path
    assert_redirected_to profile_path
  end
end
