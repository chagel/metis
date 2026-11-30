# Moved to 20261130030000_backfill_decisions_on_current_schema: an upgrade
# from before the decision log ran this before the schema the models read.
class BackfillDecisions < ActiveRecord::Migration[8.1]
  def up; end
  def down; end
end
