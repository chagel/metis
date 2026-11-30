# The kinds of action Metis takes for a user: the level each starts at on the
# decision ladder, how long an action stays open before its outcome settles,
# and, for a kind that can climb, the streak of kept outcomes that earns a
# promotion card and the highest level one reaches (docs/decisions.md).
module DecisionKind
  LEVELS = { prepare: 0, propose: 1, act_with_undo: 2, act_silently: 3 }.freeze

  # handler: the model that applies a suggestion of this kind (apply_suggestion!).
  Kind = Data.define(:key, :start, :window, :streak, :ceiling, :handler) do
    def initialize(key:, start:, window:, streak: nil, ceiling: start, handler: nil) = super

    def climbs? = streak.present?
  end

  # Only kinds with an acting handler climb; workflow and skill kinds wait for theirs.
  ALL = [
    Kind.new(key: "memory.write", start: :act_with_undo, window: 1.day, streak: 5, handler: "UserMemory"),
    Kind.new(key: "direction.pause", start: :propose, window: 1.day, streak: 5, ceiling: :act_with_undo, handler: "Direction"),
    Kind.new(key: "hunch.prepare", start: :prepare, window: nil),
    Kind.new(key: "hunch.dismiss", start: :propose, window: 1.day, streak: 5, ceiling: :act_with_undo, handler: "Hunch"),
    Kind.new(key: "skill.publish", start: :propose, window: nil),
    Kind.new(key: "workflow.gate", start: :propose, window: nil),
    Kind.new(key: "workflow.start", start: :propose, window: nil)
  ].index_by(&:key).freeze

  def self.fetch(key) = ALL.fetch(key)

  def self.climbing = ALL.values.select(&:climbs?)

  def self.acting?(level) = LEVELS.fetch(level.to_sym) >= LEVELS[:act_with_undo]
end
