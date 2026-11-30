# The kinds of action Metis takes for a user: the level each starts at on the
# decision ladder, and how long an action stays open before its outcome
# settles (docs/decisions.md).
module DecisionKind
  LEVELS = { prepare: 0, propose: 1, act_with_undo: 2, act_silently: 3 }.freeze

  Kind = Data.define(:key, :start, :window)

  ALL = [
    Kind.new(key: "memory.write", start: :act_with_undo, window: 1.day),
    Kind.new(key: "hunch.prepare", start: :prepare, window: nil),
    Kind.new(key: "skill.publish", start: :propose, window: nil),
    Kind.new(key: "workflow.gate", start: :propose, window: nil),
    Kind.new(key: "workflow.start", start: :propose, window: nil)
  ].index_by(&:key).freeze

  def self.fetch(key) = ALL.fetch(key)

  def self.acting?(level) = LEVELS.fetch(level.to_sym) >= LEVELS[:act_with_undo]
end
