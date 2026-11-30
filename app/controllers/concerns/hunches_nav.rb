# The Hunches tab's sidebar (hunches/_nav): directions with their ready
# counts, and the nav badges instead of the chat list.
module HunchesNav
  extend ActiveSupport::Concern

  included { helper_method :hunches_tab? }

  private

  def hunches_tab? = true

  def set_hunches_nav
    set_sidebar_params
    @needs_you = needs_you_conversations
    @directions = Direction.for(current_user, current_team).order(:status, :created_at)
    @ready_counts = Hunch.for(current_user, current_team).ready.group(:direction_id).count
  end
end
