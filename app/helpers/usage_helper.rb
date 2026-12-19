module UsageHelper
  # The figures every usage tile and table row shows, as [label, value] pairs.
  def usage_cells(row)
    {
      cost: format_cost(row.cost), turns: number_with_delimiter(row.turns),
      input: format_tokens(row.input_tokens), output: format_tokens(row.output_tokens),
      cache: format_tokens(row.cache_read_tokens)
    }.map { |key, value| [ t("settings.usage.show.col.#{key}"), value ] }
  end

  def usage_day_title(day)
    [ l(day.key, format: :short), *usage_cells(day).map { |label, value| "#{label}: #{value}" } ].join(" · ")
  end
end
