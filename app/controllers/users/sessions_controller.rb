class Users::SessionsController < Devise::SessionsController
  rate_limit to: 10, within: 3.minutes, only: :create, name: "ip",
             with: -> { redirect_to new_user_session_path, alert: t("flash.users.rate_limited"), status: :see_other }

  # Devise allows password params first, so the locale lookup in
  # ApplicationController would check the password (and sign in) before the
  # limit runs. Re-declaring it here moves it after the limit.
  before_action :allow_params_authentication!, only: :create
end
