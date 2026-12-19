# Spend and tokens over a period, from the usage each finished turn stores on
# its assistant Message. A turn counts against whoever sent the message that
# started it, else the conversation's owner (routines, workflow steps). With a
# viewer, only conversations that user can open count (docs/tenancy.md).
class UsageReport
  PERIODS = { "24h" => 24.hours, "7d" => 7.days, "30d" => 30.days }.freeze

  Row = Data.define(:key, :cost, :turns, :input_tokens, :output_tokens, :cache_read_tokens) do
    def self.empty(key) = new(key, 0.0, 0, 0, 0, 0)
  end

  SUMS = %w[SUM(messages.cost) COUNT(*) SUM(messages.input_tokens) SUM(messages.output_tokens)
            SUM(messages.cache_read_tokens)].map { |sql| Arel.sql(sql) }.freeze

  STARTER_JOIN = <<~SQL.squish.freeze
    LEFT JOIN LATERAL (
      SELECT starter.sender_id FROM messages starter
      WHERE starter.conversation_id = messages.conversation_id AND starter.role = 0 AND starter.id < messages.id
      ORDER BY starter.id DESC LIMIT 1
    ) starter ON true
  SQL

  attr_reader :period, :team, :since

  def initialize(period:, team: nil, viewer: nil)
    @period = PERIODS.key?(period) ? period : "7d"
    @since = PERIODS.fetch(@period).ago
    @team = team
    @viewer = viewer
  end

  def totals = @totals ||= row(nil, turns.pick(*SUMS))

  def uncosted_turns = @uncosted_turns ||= turns.where(cost: nil).count

  def by_user = grouped("COALESCE(starter.sender_id, conversations.user_id)", turns.joins(STARTER_JOIN))

  def by_team = grouped("conversations.team_id")

  def by_model = grouped("messages.model_key")

  def by_source = grouped(Conversation::KIND_SQL, turns.joins("LEFT JOIN workflow_runs ON workflow_runs.conversation_id = conversations.id"))

  # One row per calendar day in the viewer's zone, empty days included.
  def by_day
    @by_day ||= begin
      zone = Message.connection.quote(Time.zone.tzinfo.name)
      found = grouped("DATE(messages.created_at AT TIME ZONE 'UTC' AT TIME ZONE #{zone})").index_by(&:key)
      (since.to_date..Time.zone.today).map { |date| found[date] || Row.empty(date) }
    end
  end

  # A day's spend as a percentage of the busiest day's.
  def day_share(day)
    peak = by_day.map(&:cost).max
    peak.positive? ? (day.cost / peak * 100).round(1) : 0
  end

  private

  def grouped(expression, scope = turns)
    (@grouped ||= {})[expression] ||= scope.group(Arel.sql(expression)).order(Arel.sql("SUM(messages.cost) DESC NULLS LAST"))
      .pluck(Arel.sql(expression), *SUMS).map { |key, *sums| row(key, sums) }
  end

  def row(key, sums)
    cost, *counts = sums
    Row.new(key, cost.to_f, *counts.map(&:to_i))
  end

  # A fork's copied history keeps its original created_at, so it predates the fork.
  def turns
    scope = Message.settled.where.not(kind: :local_report).where(created_at: since..)
      .joins(:conversation).where("messages.created_at >= conversations.created_at")
    scope = scope.merge(Conversation.for_team(team)) if team
    scope = scope.merge(Conversation.accessible_to(@viewer)) if @viewer
    scope
  end
end
