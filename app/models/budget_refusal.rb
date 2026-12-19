# A routine fire UnattendedBudget refused, kept 30 days for the limits page.
class BudgetRefusal < ApplicationRecord
  RETENTION = 30.days

  belongs_to :user

  scope :since, ->(time) { where(created_at: time..) }

  def self.prune! = where(created_at: ...RETENTION.ago).delete_all
end
