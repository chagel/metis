# Active Storage's own controllers don't inherit from ApplicationController, so
# without this anyone could create direct uploads.
Rails.application.config.to_prepare do
  ActiveStorage::DirectUploadsController.before_action :authenticate_user!
end
