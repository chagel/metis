# A routine fire UnattendedBudget refused, kept 30 days for the limits page.
class BudgetRefusal < ApplicationRecord
  RETENTION = 30.days

  enum :kind, { runs: 0, cost: 1 }

  belongs_to :user
  belongs_to :routine, optional: true

  scope :since, ->(time) { where(created_at: time..) }
  scope :expired, -> { where(created_at: ...RETENTION.ago) }

  def self.record!(routine, kind)
    create!(user: routine.user, routine: routine, kind: kind)
    routine.user.budget_refusals.expired.delete_all
  end
end
