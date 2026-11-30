class Settings::MemoriesController < ApplicationController
  layout "settings"

  before_action :set_memory, only: %i[update destroy confirm]

  def index
    @memories = memories.newest_first.includes(memory_changes: :conversation).load
    @review = MemoryReview.routine_for(current_user, current_team)
    @last_review = MemoryReview.last_run_for(current_user, current_team)
    @proposals = current_team.skills.proposals_of(current_user).count
    @forgotten = MemoryChange.for(current_user, current_team).forgotten.recent.includes(:conversation).limit(20).load
    @suggestions = Decision.for(current_user, current_team).suggested.where(kind: "memory.write").newest_first
    @undoable = Decision.for(current_user, current_team).undoable.where(kind: "memory.write")
                        .index_by { GlobalID.parse(it.subject_gid).model_id.to_i }
    week = Agent::MemoryReport.new(current_user, current_team, since: 1.week.ago)
    @corrections_this_week = week.corrections_count
    @corrections_last_week = week.previous_corrections_count
  end

  def update
    if @memory.edit_by_user(memory_params)
      respond_with_row
    else
      redirect_to memories_path, alert: @memory.errors.full_messages.to_sentence
    end
  end

  def confirm
    @memory.confirm!
    respond_with_row
  end

  def destroy
    Membership.transaction do
      current_membership.record_memory_deletions!([ @memory.kind ])
      @memory.forget_by_user!
    end
    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.remove(helpers.dom_id(@memory)) }
      format.html { redirect_to memories_path, notice: t("flash.settings.memories.destroy.notice") }
    end
  end

  def clear
    Membership.transaction do
      current_membership.record_memory_deletions!(memories.pluck(:kind))
      memories.each(&:forget_by_user!)
    end
    redirect_to memories_path, notice: t("flash.settings.memories.clear.notice")
  end

  private

  def memories = UserMemory.for(current_user, current_team)

  def set_memory
    @memory = memories.find(params[:id])
  end

  def memory_params
    params.require(:user_memory).permit(:content, :due_on)
  end

  def respond_with_row
    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.replace(helpers.dom_id(@memory), partial: "settings/memories/memory", locals: { memory: @memory }) }
      format.html { redirect_to memories_path }
    end
  end
end
