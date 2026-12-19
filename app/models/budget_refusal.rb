# A routine fire UnattendedBudget refused, kept 30 days for the limits page.
class BudgetRefusal < ApplicationRecord
  RETENTION = 30.days

  belongs_to :user

  scope :since, ->(time) { where(created_at: time..) }
  scope :expired, -> { where(created_at: ...RETENTION.ago) }

  def self.record!(user)
    user.budget_refusals.create!
    user.budget_refusals.expired.delete_all
  end
end
