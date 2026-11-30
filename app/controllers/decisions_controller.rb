# Activity on the Hunches tab: what Metis prepared, proposed or did, how each
# turned out, and Undo while an action's window is open.
class DecisionsController < ApplicationController
  include HunchesNav

  layout "chat"

  PAGE_SIZE = 50

  before_action :set_hunches_nav, only: :index

  def index
    @filter = :activity
    @pagy, @decisions = pagy(:countless, decisions.newest_first.includes(:conversation), limit: PAGE_SIZE)
    @outcomes = Decision.outcome_counts(decisions.where(decided_at: 30.days.ago..))
  end

  def undo
    decisions.find(params[:id]).undo!
    redirect_back fallback_location: decisions_path, notice: t("flash.decisions.undo.notice")
  rescue Decision::CannotUndo => e
    redirect_back fallback_location: decisions_path, alert: e.message
  end

  def apply
    decisions.find(params[:id]).apply!
    redirect_back fallback_location: decisions_path, notice: t("flash.decisions.apply.notice")
  rescue Decision::CannotApply => e
    redirect_back fallback_location: decisions_path, alert: e.message
  end

  def dismiss
    decisions.find(params[:id]).dismiss!
    redirect_back fallback_location: decisions_path, notice: t("flash.decisions.dismiss.notice")
  rescue Decision::CannotApply => e
    redirect_back fallback_location: decisions_path, alert: e.message
  end

  private

  def decisions = Decision.for(current_user, current_team)
end
