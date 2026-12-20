require "test_helper"

class Settings::LimitsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @superuser = User.create!(email: "super-#{SecureRandom.hex(4)}@example.com", password: "password123", superuser: true)
    @member = User.create!(email: "member-#{SecureRandom.hex(4)}@example.com", password: "password123")
    @routine = @member.personal_team.routines.create!(user: @member, name: "Nightly", prompt: "Go", cron: "0 9 * * *")
  end

  test "a member can't open or change the limits" do
    sign_in @member
    get limits_path
    assert_redirected_to models_path

    patch limits_path, params: { deployment_setting: { unattended_daily_runs: 999 } }
    assert_redirected_to models_path
    assert_nil DeploymentSetting.first
  end

  test "a superuser saves new limits" do
    sign_in @superuser
    patch limits_path, params: { deployment_setting: { unattended_daily_runs: 200, unattended_daily_cost: "40.5" } }

    assert_redirected_to limits_path
    assert_equal 200, DeploymentSetting.current.unattended_runs_limit
    assert_in_delta 40.5, DeploymentSetting.current.unattended_cost_limit
  end

  test "a blank limit falls back to the default; a negative one is refused" do
    sign_in @superuser
    patch limits_path, params: { deployment_setting: { unattended_daily_runs: "", unattended_daily_cost: "" } }
    assert_equal Rails.application.config.x.agent.unattended_daily_runs, DeploymentSetting.current.unattended_runs_limit

    patch limits_path, params: { deployment_setting: { unattended_daily_runs: -1 } }
    assert_response :unprocessable_entity
  end

  test "the page lists users near a limit and warns" do
    DeploymentSetting.current.update!(unattended_daily_runs: 1)
    @routine.fire!
    @member.budget_refusals.create!

    sign_in @superuser
    get limits_path

    assert_response :success
    assert_select ".skills-tab.is-active", "Limits"
    assert_select ".nav-item.on", "Usage"
    assert_select ".flash.alert", /1 user at a limit · 1 fire refused/
    assert_select ".limits-row--over td", @member.email
  end

  test "the routines list warns its owner at a limit" do
    DeploymentSetting.current.update!(unattended_daily_runs: 1)
    @routine.fire!

    sign_in @member
    get routines_path

    assert_select ".flash.alert", /at their daily limit/
  end

  test "overlapping first saves share one row" do
    sign_in @superuser
    stale = DeploymentSetting.current
    DeploymentSetting.current.update!(unattended_daily_cost: 5)
    lookups = [ stale ]
    original = DeploymentSetting.method(:current)
    DeploymentSetting.define_singleton_method(:current) { lookups.shift || original.call }

    patch limits_path, params: { deployment_setting: { unattended_daily_runs: 200 } }

    assert_redirected_to limits_path
    assert_equal [ [ 200, 5 ] ], DeploymentSetting.pluck(:unattended_daily_runs, :unattended_daily_cost)
  ensure
    DeploymentSetting.define_singleton_method(:current, original) if original
  end

  test "after a cap is raised, past refusals aren't shown as a current block" do
    DeploymentSetting.current.update!(unattended_daily_runs: 100)
    @routine.fire!
    @member.budget_refusals.create!

    sign_in @member
    get routines_path
    assert_select ".flash.alert", /1 of 100 runs.*1 fire was refused/m
    assert_select ".flash.alert", text: /at their daily limit/, count: 0
    sign_out @member

    sign_in @superuser
    get limits_path
    assert_select ".flash.alert", /\A\s*1 fire refused\s*\z/
  end

  test "refusals before the caps were raised don't keep the page red" do
    @routine.fire!
    @member.budget_refusals.create!(created_at: 1.hour.ago)
    DeploymentSetting.current.update!(unattended_daily_runs: 100)

    sign_in @superuser
    get limits_path
    assert_select ".flash", count: 0
    assert_select ".limits-row--ok td", text: "1"
    sign_out @superuser

    sign_in @member
    get routines_path
    assert_select ".flash.notice", /\A\s*1 fire was refused in the last 24 hours\.\s*\z/
    assert_select ".flash.alert", count: 0
  end

  test "a zero cap says runs are off rather than waiting on the window" do
    DeploymentSetting.current.update!(unattended_daily_runs: 0)
    sign_in @member
    get routines_path

    assert_select ".flash.alert", /turned off/
    assert_select ".flash.alert", text: /older runs/, count: 0
  end

  test "a refused save keeps showing the caps in force" do
    DeploymentSetting.current.update!(unattended_daily_runs: 100)
    @routine.fire!
    sign_in @superuser
    patch limits_path, params: { deployment_setting: { unattended_daily_runs: -1 } }

    assert_response :unprocessable_entity
    assert_select ".limits-row--ok td", "1 / 100"
    assert_select "input[name='deployment_setting[unattended_daily_runs]'][value='-1']"
  end

  test "limits beyond the columns' capacity are refused" do
    sign_in @superuser
    [ { unattended_daily_runs: 2_147_483_648 }, { unattended_daily_cost: "100000000" }, { unattended_daily_cost: "99999999.995" } ].each do |params|
      patch limits_path, params: { deployment_setting: params }
      assert_response :unprocessable_entity
    end

    patch limits_path, params: { deployment_setting: { unattended_daily_runs: 2_147_483_647, unattended_daily_cost: "99999999.99" } }
    assert_redirected_to limits_path
  end
end
