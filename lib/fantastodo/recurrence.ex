defmodule Fantastodo.Recurrence do
  @moduledoc """
  Repeat rules for items, stored as plain maps with string keys in
  `items.recurrence` (jsonb). Pure functions only.

  Rule types:

    * `%{"type" => "daily", "every" => n}`: every n days.
    * `%{"type" => "weekly", "every" => n, "days" => [1, 3]}`: on ISO
      weekdays (1 = Monday) every n weeks.
    * `%{"type" => "monthly_day", "every" => n, "day" => 15}`: on that day
      of the month every n months. Days past the month's end clamp to the
      last day; `-1` means the last day.
    * `%{"type" => "monthly_weekday", "every" => n, "week" => 2, "weekday" => 2}`:
      the 2nd Tuesday every n months. `week` is 1..4, or -1 for the last.
    * `%{"type" => "yearly", "month" => 3, "day" => 14}`: every year.
    * `%{"type" => "after_completion", "every" => n, "unit" => "day"}`: n
      days (or "week", "month") after the item is finished.

  Fixed schedules roll forward to the first occurrence after both the
  current due date and today, so finishing an overdue daily item doesn't
  leave it overdue. Every-n-weeks/months cycles stay aligned with the
  current due date.
  """

  @types ~w(daily weekly monthly_day monthly_weekday yearly after_completion)
  @units ~w(day week month)

  @weekday_names %{
    1 => "Mon",
    2 => "Tue",
    3 => "Wed",
    4 => "Thu",
    5 => "Fri",
    6 => "Sat",
    7 => "Sun"
  }

  @month_names ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

  @doc "Rule type names."
  def types, do: @types

  @doc """
  Checks a rule's shape. Returns `{:ok, normalized_rule}` or `:error`.
  Integers given as strings (from forms) are converted.
  """
  def validate(%{"type" => type} = rule) when type in @types do
    rule = Map.new(rule, fn {k, v} -> {k, normalize_value(k, v)} end)

    if valid?(rule), do: {:ok, Map.take(rule, keys(type))}, else: :error
  end

  def validate(_rule), do: :error

  defp keys("daily"), do: ~w(type every)
  defp keys("weekly"), do: ~w(type every days)
  defp keys("monthly_day"), do: ~w(type every day)
  defp keys("monthly_weekday"), do: ~w(type every week weekday)
  defp keys("yearly"), do: ~w(type month day)
  defp keys("after_completion"), do: ~w(type every unit)

  defp normalize_value("days", days) when is_list(days), do: Enum.map(days, &to_int/1)
  defp normalize_value(key, value) when key in ~w(type unit), do: value
  defp normalize_value(_key, value), do: to_int(value)

  defp to_int(value) when is_integer(value), do: value

  defp to_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp to_int(_), do: nil

  defp valid?(%{"type" => "daily"} = r), do: every?(r)

  defp valid?(%{"type" => "weekly", "days" => days} = r) when is_list(days) and days != [],
    do: every?(r) and Enum.all?(days, &(&1 in 1..7))

  defp valid?(%{"type" => "monthly_day", "day" => day} = r) when is_integer(day),
    do: every?(r) and (day in 1..31 or day == -1)

  defp valid?(%{"type" => "monthly_weekday", "week" => week, "weekday" => wd} = r)
       when is_integer(week) and is_integer(wd),
       do: every?(r) and (week in 1..4 or week == -1) and wd in 1..7

  defp valid?(%{"type" => "yearly", "month" => m, "day" => d})
       when is_integer(m) and is_integer(d),
       do: m in 1..12 and d in 1..31

  defp valid?(%{"type" => "after_completion", "unit" => unit} = r) when unit in @units,
    do: every?(r)

  defp valid?(_), do: false

  defp every?(%{"every" => n}) when is_integer(n), do: n in 1..365
  defp every?(_), do: false

  @doc """
  The next due date after finishing an item that was due on `due` (nil if
  it had none), when finished on `today`.
  """
  def next_date(rule, due, today)

  def next_date(%{"type" => "after_completion", "every" => n, "unit" => unit}, _due, today) do
    shift(today, n, unit)
  end

  def next_date(rule, nil, today), do: first_on_or_after(rule, today, today)

  def next_date(rule, %Date{} = due, %Date{} = today) do
    after_date = if Date.compare(due, today) == :gt, do: due, else: today
    first_on_or_after(rule, Date.add(after_date, 1), due)
  end

  @doc """
  The first occurrence on or after `from`. `anchor` is a date on the
  schedule (the current due date), used to keep every-n cycles aligned.
  """
  def first_on_or_after(rule, from, anchor \\ nil)

  # With no due date yet, an after-completion item is due right away.
  def first_on_or_after(%{"type" => "after_completion"}, from, _anchor), do: from

  def first_on_or_after(%{"type" => "daily", "every" => 1}, from, _anchor), do: from

  def first_on_or_after(%{"type" => "daily", "every" => n}, from, anchor) do
    anchor = anchor || from
    gap = Date.diff(from, anchor)
    if gap <= 0, do: anchor, else: Date.add(anchor, ceil_div(gap, n) * n)
  end

  def first_on_or_after(%{"type" => "weekly", "every" => n, "days" => days}, from, anchor) do
    anchor_week = week_start(anchor || from)

    Stream.iterate(from, &Date.add(&1, 1))
    |> Stream.take(7 * n + 7)
    |> Enum.find(fn date ->
      weeks_apart = div(Date.diff(week_start(date), anchor_week), 7)
      Date.day_of_week(date) in days and Integer.mod(weeks_apart, n) == 0
    end)
  end

  def first_on_or_after(%{"type" => "monthly_day", "every" => n} = rule, from, anchor) do
    find_monthly(from, anchor, n, fn year, month -> month_day(year, month, rule["day"]) end)
  end

  def first_on_or_after(%{"type" => "monthly_weekday", "every" => n} = rule, from, anchor) do
    find_monthly(from, anchor, n, fn year, month ->
      nth_weekday(year, month, rule["week"], rule["weekday"])
    end)
  end

  def first_on_or_after(%{"type" => "yearly", "month" => month, "day" => day}, from, _anchor) do
    Enum.find_value(from.year..(from.year + 1), fn year ->
      date = month_day(year, month, day)
      if Date.compare(date, from) != :lt, do: date
    end)
  end

  # Months on the cycle (every n months from the anchor's month), from the
  # month of `from` onwards.
  defp find_monthly(from, anchor, n, date_in_month) do
    anchor = anchor || from
    anchor_index = anchor.year * 12 + anchor.month - 1
    from_index = from.year * 12 + from.month - 1
    offset = Integer.mod(from_index - anchor_index, n)
    first_index = if offset == 0, do: from_index, else: from_index + (n - offset)

    first_index
    |> Stream.iterate(&(&1 + n))
    |> Stream.map(fn index -> date_in_month.(div(index, 12), rem(index, 12) + 1) end)
    |> Enum.find(&(Date.compare(&1, from) != :lt))
  end

  defp month_day(year, month, -1),
    do: Date.new!(year, month, Date.days_in_month(Date.new!(year, month, 1)))

  defp month_day(year, month, day) do
    last = Date.days_in_month(Date.new!(year, month, 1))
    Date.new!(year, month, min(day, last))
  end

  # The nth weekday (1..4, or -1 for last) of a month.
  defp nth_weekday(year, month, -1, weekday) do
    last = month_day(year, month, -1)
    back = Integer.mod(Date.day_of_week(last) - weekday, 7)
    Date.add(last, -back)
  end

  defp nth_weekday(year, month, week, weekday) do
    first = Date.new!(year, month, 1)
    forward = Integer.mod(weekday - Date.day_of_week(first), 7)
    Date.add(first, forward + (week - 1) * 7)
  end

  defp week_start(date), do: Date.add(date, 1 - Date.day_of_week(date))

  defp shift(date, n, "day"), do: Date.add(date, n)
  defp shift(date, n, "week"), do: Date.add(date, 7 * n)
  defp shift(date, n, "month"), do: Date.shift(date, month: n)

  defp ceil_div(a, b), do: div(a + b - 1, b)

  @doc "A short description, e.g. \"every 2 weeks on Mon, Thu\"."
  def describe(nil), do: nil
  def describe(%{"type" => "daily", "every" => 1}), do: "every day"
  def describe(%{"type" => "daily", "every" => n}), do: "every #{n} days"

  def describe(%{"type" => "weekly", "every" => n, "days" => days}) do
    day_names =
      cond do
        Enum.sort(days) == [1, 2, 3, 4, 5] -> "weekdays"
        Enum.sort(days) == [6, 7] -> "weekends"
        true -> days |> Enum.sort() |> Enum.map_join(", ", &@weekday_names[&1])
      end

    case n do
      1 -> "every week on #{day_names}"
      n -> "every #{n} weeks on #{day_names}"
    end
  end

  def describe(%{"type" => "monthly_day", "every" => n, "day" => day}) do
    day_text = if day == -1, do: "the last day", else: "the #{ordinal(day)}"
    "#{every_months(n)} on #{day_text}"
  end

  def describe(%{"type" => "monthly_weekday", "every" => n, "week" => week, "weekday" => wd}) do
    week_text = if week == -1, do: "last", else: ordinal(week)
    "#{every_months(n)} on the #{week_text} #{@weekday_names[wd]}"
  end

  def describe(%{"type" => "yearly", "month" => month, "day" => day}),
    do: "every year on #{Enum.at(@month_names, month - 1)} #{day}"

  def describe(%{"type" => "after_completion", "every" => n, "unit" => unit}) do
    unit_text = if n == 1, do: unit, else: unit <> "s"
    "#{n} #{unit_text} after done"
  end

  def describe(_), do: "custom"

  defp every_months(1), do: "every month"
  defp every_months(n), do: "every #{n} months"

  @doc "1st, 2nd, 3rd, 4th..."
  def ordinal(n) when rem(div(n, 10), 10) == 1, do: "#{n}th"
  def ordinal(n) when rem(n, 10) == 1, do: "#{n}st"
  def ordinal(n) when rem(n, 10) == 2, do: "#{n}nd"
  def ordinal(n) when rem(n, 10) == 3, do: "#{n}rd"
  def ordinal(n), do: "#{n}th"

  @doc "Weekday number to short name."
  def weekday_name(n), do: @weekday_names[n]
end
