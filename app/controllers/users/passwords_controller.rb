class Users::PasswordsController < Devise::PasswordsController
  RATE_LIMITED = -> { redirect_to new_user_password_path, alert: t("flash.users.rate_limited"), status: :see_other }

  rate_limit to: 10, within: 1.hour, only: :create, name: "ip", with: RATE_LIMITED
  rate_limit to: 3, within: 1.hour, only: :create, name: "email", with: RATE_LIMITED,
             by: -> { params.dig(:user, :email).to_s.strip.downcase }
end
