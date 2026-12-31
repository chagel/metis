require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Metis
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Locale files are organized one folder per language (config/locales/en,
    # config/locales/zh-CN, …); the default load_path glob is non-recursive.
    config.i18n.load_path += Dir[Rails.root.join("config/locales/**/*.{rb,yml}")]
    # The locales we ship — also caps what rails-i18n loads (it provides the
    # framework-default datetime/number/errors translations Rails omits for
    # non-English locales) so it doesn't carry data for ~100 others.
    config.i18n.available_locales = %i[en zh-CN]

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Serve Active Storage blobs/representations under /files instead of
    # the default /rails/active_storage.
    config.active_storage.routes_prefix = "/files"

    # File links work without a session (bridge workers, sandboxed agents and
    # shared chats need that), so they expire. A week outlasts a run that
    # waits on approval; pages render fresh links on every view.
    config.active_storage.urls_expire_in = 7.days
  end
end
