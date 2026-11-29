# Hourly: fires Foresight once, focused on a commitment or goal due today or
# tomorrow, from PREP_HOUR in the routine's zone. See docs/hunches.md.
class PrepareDueCommitmentsJob < ApplicationJob
  queue_as :default

  PREP_HOUR = 8

  def perform
    UserMemory.due_unprepared.where(due_on: (Date.current - 1)..(Date.current + 2)).includes(:user, :team).find_each do |memory|
      prepare(memory)
    end
  end

  private

  def prepare(memory)
    routine = Foresight.routine_for(memory.user, memory.team)
    return unless routine&.enabled?

    now = Time.current.in_time_zone(routine.timezone)
    return unless now.hour >= PREP_HOUR && memory.due_on.between?(now.to_date, now.to_date + 1)

    fire(routine, memory) unless Hunch.for(memory.user, memory.team).ready.exists?(source_memory: memory)
    memory.update_columns(prepared_for_due_on: memory.due_on)
  end

  # Over budget, this due date is skipped, not retried.
  def fire(routine, memory)
    routine.fire!(note: I18n.t("hunches.prompt.due", id: memory.id, content: memory.content, due: memory.due_on.iso8601))
  rescue UnattendedBudget::Exceeded
    nil
  end
end
