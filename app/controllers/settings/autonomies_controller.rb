# How far Metis acts for this user in this team, per kind of action: the
# levels page, and the answers to a promotion card.
class Settings::AutonomiesController < ApplicationController
  layout "settings"

  ANSWERS = %w[promote lower snooze never allow].freeze

  before_action :set_autonomy, only: ANSWERS

  def index
    @autonomies = DecisionKind.climbing.map { Autonomy.fetch(current_user, current_team, it.key) }
  end

  ANSWERS.each do |answer|
    define_method(answer) do
      @autonomy.public_send(:"#{answer}!")
      redirect_back fallback_location: autonomies_path, notice: t("flash.autonomies.#{answer}.notice", kind: helpers.kind_label(@autonomy.kind))
    end
  end

  private

  def set_autonomy
    @autonomy = Autonomy.for(current_user, current_team).find(params[:id])
  end
end
