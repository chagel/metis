# Spend and tokens over a period, from the usage each finished turn stores on
# its assistant Message. A turn counts against whoever sent the message that
# started it, else the conversation's owner (routines, workflow steps).
class UsageReport
  PERIODS = { "24h" => 24.hours, "7d" => 7.days, "30d" => 30.days }.freeze

  Row = Data.define(:key, :cost, :turns, :input_tokens, :output_tokens, :cache_read_tokens)

  SUMS = [
    "COALESCE(SUM(messages.cost), 0)",
    "COUNT(*)",
    "COALESCE(SUM(messages.input_tokens), 0)",
    "COALESCE(SUM(messages.output_tokens), 0)",
    "COALESCE(SUM(messages.cache_read_tokens), 0)"
  ].map { |sql| Arel.sql(sql) }.freeze

  ACTOR = "COALESCE(trigger.sender_id, conversations.user_id)".freeze
  SOURCE = "CASE WHEN conversations.routine_id IS NOT NULL THEN 'routine' " \
           "WHEN workflow_runs.id IS NOT NULL THEN 'workflow' ELSE 'chat' END".freeze

  attr_reader :period, :team

  def initialize(period:, team: nil)
    @period = PERIODS.key?(period) ? period : "7d"
    @team = team
  end

  def since = PERIODS.fetch(period).ago

  def totals = rows(nil).first || Row.new(nil, 0.0, 0, 0, 0, 0)

  def uncosted_turns = turns.where(cost: nil).count

  def by_user = rows(ACTOR)

  def by_team = rows("conversations.team_id")

  def by_model = rows("COALESCE(messages.model_key, '')")

  def by_source = rows(SOURCE)

  # One row per calendar day in the viewer's zone, empty days included.
  def by_day
    day = "DATE(messages.created_at AT TIME ZONE 'UTC' AT TIME ZONE #{Message.connection.quote(Time.zone.tzinfo.name)})"
    found = rows(day).index_by(&:key)
    (since.to_date..Time.zone.today).map { |date| found[date] || Row.new(date, 0.0, 0, 0, 0, 0) }
  end

  private

  def rows(group)
    (@rows ||= {})[group] ||= begin
      relation = group ? turns.group(Arel.sql(group)).order(SUMS.first.desc) : turns
      relation.pluck(*[ (Arel.sql(group) if group), *SUMS ].compact).map do |values|
        values = [ nil, *values ] unless group
        key, cost, *counts = values
        Row.new(key, cost.to_f, *counts.map(&:to_i))
      end
    end
  end

  def turns
    scope = Message.assistant.where(created_at: since..).where.not(streaming_status: %i[pending streaming])
      .joins(:conversation)
      .joins("LEFT JOIN workflow_runs ON workflow_runs.conversation_id = conversations.id")
      .joins(<<~SQL.squish)
        LEFT JOIN LATERAL (
          SELECT starter.sender_id FROM messages starter
          WHERE starter.conversation_id = messages.conversation_id AND starter.role = 0 AND starter.id < messages.id
          ORDER BY starter.id DESC LIMIT 1
        ) trigger ON true
      SQL
    team ? scope.where(conversations: { team_id: team.id }) : scope
  end
end
