defmodule Fantastodo.DateText do
  @moduledoc """
  Reads dates, times and repeat rules from text, in the style of Todoist:

    * `parse_recurrence/2`: "every 2 weeks on mon, thu at 9am" into a
      `Fantastodo.Recurrence` rule plus an optional time. Also used to
      convert repeat strings imported from Todoist.
    * `parse_date/2`: "tomorrow", "fri", "jan 5", "in 3 days"...
    * `extract/2`: pulls a trailing date, time or repeat phrase off a quick-add
      line: "pay rent every 1st at 9am" gives the title "pay rent" plus the
      rule and time.

  Everything is case-insensitive and English only. Weekdays are ISO numbers
  (1 = Monday).
  """

  alias Fantastodo.Recurrence

  @weekdays %{
    "mon" => 1,
    "monday" => 1,
    "mondays" => 1,
    "tue" => 2,
    "tues" => 2,
    "tuesday" => 2,
    "tuesdays" => 2,
    "wed" => 3,
    "weds" => 3,
    "wednesday" => 3,
    "wednesdays" => 3,
    "thu" => 4,
    "thur" => 4,
    "thurs" => 4,
    "thursday" => 4,
    "thursdays" => 4,
    "fri" => 5,
    "friday" => 5,
    "fridays" => 5,
    "sat" => 6,
    "saturday" => 6,
    "saturdays" => 6,
    "sun" => 7,
    "sunday" => 7,
    "sundays" => 7
  }

  @months %{
    "jan" => 1,
    "january" => 1,
    "feb" => 2,
    "february" => 2,
    "mar" => 3,
    "march" => 3,
    "apr" => 4,
    "april" => 4,
    "may" => 5,
    "jun" => 6,
    "june" => 6,
    "jul" => 7,
    "july" => 7,
    "aug" => 8,
    "august" => 8,
    "sep" => 9,
    "sept" => 9,
    "september" => 9,
    "oct" => 10,
    "october" => 10,
    "nov" => 11,
    "november" => 11,
    "dec" => 12,
    "december" => 12
  }

  @nth %{
    "first" => 1,
    "1st" => 1,
    "second" => 2,
    "2nd" => 2,
    "third" => 3,
    "3rd" => 3,
    "fourth" => 4,
    "4th" => 4,
    "last" => -1
  }

  @units %{
    "day" => "day",
    "days" => "day",
    "week" => "week",
    "weeks" => "week",
    "month" => "month",
    "months" => "month"
  }

  @recurrence_starts ~w(every every! daily weekly monthly yearly annually after)

  ## Quick add

  @doc """
  Splits a trailing date, time or repeat phrase off `text`.

  Returns `{title, attrs}` where attrs may hold `"due_date"`, `"due_time"`
  and `"recurrence"`. A phrase is only taken when some title is left.
  """
  def extract(text, %Date{} = today) do
    words = String.split(text)

    case extract_recurrence(words, today) do
      {:ok, title_words, attrs} -> {Enum.join(title_words, " "), attrs}
      :error -> extract_date_time(words, today)
    end
  end

  defp extract_recurrence(words, today) do
    lower = Enum.map(words, &String.downcase/1)

    1..(length(words) - 1)//1
    |> Enum.find_value(:error, fn index ->
      suffix = Enum.drop(lower, index)

      with true <- hd(suffix) in @recurrence_starts,
           {:ok, rule, time} <- parse_recurrence(Enum.join(suffix, " "), today) do
        due = Recurrence.first_on_or_after(rule, today, today)

        attrs =
          %{"recurrence" => rule, "due_date" => due}
          |> put_time(time)

        {:ok, Enum.take(words, index), attrs}
      else
        _ -> nil
      end
    end)
  end

  defp extract_date_time(words, today) do
    {words, time} = take_trailing_time(words)
    {words, date} = take_trailing_date(words, today)
    {words, time} = if time, do: {words, time}, else: take_trailing_time(words)

    attrs =
      cond do
        date -> %{"due_date" => date}
        time -> %{"due_date" => today}
        true -> %{}
      end

    {Enum.join(words, " "), put_time(attrs, time)}
  end

  defp put_time(attrs, nil), do: attrs
  defp put_time(attrs, time), do: Map.put(attrs, "due_time", time)

  # "... at 5pm", "... 5pm", "... at 17:30". Keeps at least one word.
  defp take_trailing_time(words) when length(words) >= 2 do
    lower = Enum.map(words, &String.downcase/1)
    n = length(words)

    candidates = [
      {2, Enum.take(lower, -2) |> Enum.join(" ")},
      {1, List.last(lower)}
    ]

    Enum.find_value(candidates, {words, nil}, fn {count, phrase} ->
      phrase = String.replace_prefix(phrase, "at ", "")

      with true <- n - count >= 1,
           {:ok, time} <- parse_time(phrase) do
        {Enum.take(words, n - count), time}
      else
        _ -> nil
      end
    end)
  end

  defp take_trailing_time(words), do: {words, nil}

  # The longest trailing date phrase (up to 4 words), keeping at least one word.
  defp take_trailing_date(words, today) do
    lower = Enum.map(words, &String.downcase/1)
    n = length(words)

    Enum.find_value(min(4, n - 1)..1//-1, {words, nil}, fn count ->
      phrase =
        lower
        |> Enum.take(-count)
        |> Enum.join(" ")
        |> String.replace(~r/^(on|by|due) /, "")

      case parse_date(phrase, today) do
        {:ok, date} -> {Enum.take(words, n - count), date}
        :error -> nil
      end
    end)
  end

  ## Dates and times

  @doc """
  Parses a date phrase relative to `today`. Returns `{:ok, date}` or
  `:error`. A weekday means its next occurrence after today; a month and
  day without a year means the next one on or after today.
  """
  def parse_date(text, %Date{} = today) do
    text = text |> String.downcase() |> String.trim()

    case String.split(text) do
      [word] when word in ["today", "tod"] ->
        {:ok, today}

      [word] when word in ["tomorrow", "tmr", "tmrw"] ->
        {:ok, Date.add(today, 1)}

      ["next", "week"] ->
        {:ok, Date.add(today, 8 - Date.day_of_week(today))}

      ["next", "month"] ->
        {:ok, today |> Date.shift(month: 1) |> Date.beginning_of_month()}

      [w] when w in ["weekend", "saturday"] ->
        {:ok, next_weekday(today, 6)}

      ["this", "weekend"] ->
        {:ok, next_weekday(today, 6)}

      ["next", day] ->
        with {:ok, wd} <- Map.fetch(@weekdays, day), do: {:ok, next_weekday(today, wd)}

      ["in", n, unit] ->
        with {:ok, n} <- parse_int(n),
             {:ok, unit} <- Map.fetch(@units, unit) do
          {:ok, shift(today, n, unit)}
        end

      [word] ->
        cond do
          Map.has_key?(@weekdays, word) -> {:ok, next_weekday(today, @weekdays[word])}
          true -> parse_numeric_date(word, today)
        end

      [a, b] ->
        month_and_day(a, b, today)

      [a, b, year] ->
        with {:ok, date} <- month_and_day(a, b, today),
             {:ok, year} <- parse_int(year),
             true <- year in 2000..2200,
             {:ok, date} <- Date.new(year, date.month, date.day) do
          {:ok, date}
        else
          _ -> :error
        end

      _ ->
        :error
    end
  end

  # "2026-12-25" or US style "12/25", "12/25/2026".
  defp parse_numeric_date(word, today) do
    cond do
      match = Regex.run(~r/^(\d{4})-(\d{1,2})-(\d{1,2})$/, word) ->
        [_, y, m, d] = match

        Date.new(String.to_integer(y), String.to_integer(m), String.to_integer(d))
        |> ok_or_error()

      match = Regex.run(~r/^(\d{1,2})\/(\d{1,2})(?:\/(\d{2,4}))?$/, word) ->
        [_, m, d | year] = match
        month = String.to_integer(m)
        day = String.to_integer(d)

        case year do
          [y] ->
            y = String.to_integer(y)
            y = if y < 100, do: 2000 + y, else: y
            Date.new(y, month, day) |> ok_or_error()

          _ ->
            next_month_day(month, day, today)
        end

      true ->
        :error
    end
  end

  defp month_and_day(a, b, today) do
    cond do
      Map.has_key?(@months, a) ->
        with {:ok, day} <- parse_day(b), do: next_month_day(@months[a], day, today)

      Map.has_key?(@months, b) ->
        with {:ok, day} <- parse_day(a), do: next_month_day(@months[b], day, today)

      true ->
        :error
    end
  end

  defp next_month_day(month, day, today) do
    with {:ok, this_year} <- Date.new(today.year, month, day) do
      if Date.compare(this_year, today) == :lt,
        do: Date.new(today.year + 1, month, day) |> ok_or_error(),
        else: {:ok, this_year}
    else
      _ -> :error
    end
  end

  defp ok_or_error({:ok, _} = ok), do: ok
  defp ok_or_error(_), do: :error

  @doc """
  Parses "9am", "9:30 pm", "17:00", "noon" or "midnight". Returns
  `{:ok, %Time{}}` or `:error`.
  """
  def parse_time(text) do
    text = text |> String.downcase() |> String.trim()

    cond do
      text == "noon" ->
        {:ok, ~T[12:00:00]}

      text == "midnight" ->
        {:ok, ~T[00:00:00]}

      match = Regex.run(~r/^(\d{1,2})(?::(\d{2}))?\s?(am|pm)$/, text) ->
        [_, h, m, half] = match
        hour = String.to_integer(h)
        minute = if m == "", do: 0, else: String.to_integer(m)

        hour =
          case {hour, half} do
            {12, "am"} -> 0
            {12, "pm"} -> 12
            {h, "pm"} -> h + 12
            {h, "am"} -> h
          end

        Time.new(hour, minute, 0) |> ok_or_error()

      match = Regex.run(~r/^(\d{1,2}):(\d{2})$/, text) ->
        [_, h, m] = match
        Time.new(String.to_integer(h), String.to_integer(m), 0) |> ok_or_error()

      true ->
        :error
    end
  end

  ## Recurrence

  @doc """
  Parses a repeat phrase. `today` supplies the weekday or day of month for
  forms like "every week" or "every month". Returns
  `{:ok, rule, time_or_nil}` or `:error`.

  Handles: daily/weekly/monthly/yearly, "every [n|other] day/week/month/year",
  "every weekday", "every weekend", "every mon, wed and fri", "every other
  tue", "every 2 weeks on mon", "every 15th", "every month on the 1st",
  "every last day", "every 2nd tue", "every last fri of the month", "every
  jan 5", "every! 3 days", "every 3 days!", "after 3 days", and a trailing
  "at <time>".
  """
  def parse_recurrence(text, %Date{} = today) do
    text =
      text
      |> String.downcase()
      |> String.replace(",", " , ")
      |> String.trim()

    {text, time} = split_time(text)

    with {:ok, rule} <- parse_rule(String.split(text), today),
         {:ok, rule} <- Recurrence.validate(rule) do
      {:ok, rule, time}
    else
      _ -> :error
    end
  end

  defp split_time(text) do
    case Regex.run(~r/^(.*?)\s+at\s+(\S+(?:\s?[ap]m)?)$/, text) do
      [_, rest, time_text] ->
        case parse_time(time_text) do
          {:ok, time} -> {rest, time}
          :error -> {text, nil}
        end

      nil ->
        {text, nil}
    end
  end

  defp parse_rule(["daily"], _today), do: {:ok, daily(1)}
  defp parse_rule(["weekly"], today), do: {:ok, weekly(1, [Date.day_of_week(today)])}
  defp parse_rule(["monthly"], today), do: {:ok, monthly_day(1, today.day)}
  defp parse_rule([w], today) when w in ["yearly", "annually"], do: {:ok, yearly(today)}

  # After completion: "every! 3 days", "every! day", "after 3 days", "every 3 days!"
  defp parse_rule(["every!" | rest], _today), do: after_completion(rest)
  defp parse_rule(["after" | rest], _today), do: after_completion(rest)

  defp parse_rule(["every" | rest], today) do
    if rest != [] and String.ends_with?(List.last(rest), "!") do
      rest
      |> List.update_at(-1, &String.trim_trailing(&1, "!"))
      |> after_completion()
    else
      parse_every(rest, today)
    end
  end

  defp parse_rule(_words, _today), do: :error

  defp after_completion([unit]), do: after_completion(["1", unit])

  defp after_completion([n, unit]) do
    with {:ok, n} <- parse_count(n),
         {:ok, unit} <- Map.fetch(@units, unit) do
      {:ok, %{"type" => "after_completion", "every" => n, "unit" => unit}}
    end
  end

  defp after_completion(_), do: :error

  defp parse_every(["day"], _today), do: {:ok, daily(1)}
  defp parse_every(["week"], today), do: {:ok, weekly(1, [Date.day_of_week(today)])}
  defp parse_every(["month"], today), do: {:ok, monthly_day(1, today.day)}
  defp parse_every(["year"], today), do: {:ok, yearly(today)}

  defp parse_every([w], _today) when w in ["weekday", "workday", "weekdays", "workdays"],
    do: {:ok, weekly(1, [1, 2, 3, 4, 5])}

  defp parse_every([w], _today) when w in ["weekend", "weekends"], do: {:ok, weekly(1, [6, 7])}

  defp parse_every(["last", "day" | of_month], _today) do
    if of_month in [[], ["of", "the", "month"], ["of", "month"]],
      do: {:ok, monthly_day(1, -1)},
      else: :error
  end

  # "every month on the 15th", "every 2 months on the 2nd tue"
  defp parse_every(["month", "on" | rest], today), do: parse_every_months(1, rest, today)

  # "every week on mon"
  defp parse_every(["week", "on" | days], _today), do: weekly_days(1, days)

  # "every other ..." means every 2.
  defp parse_every(["other" | rest], today), do: parse_every_n(2, rest, today)

  defp parse_every([first | rest] = words, today) do
    cond do
      # "every jan 5", "every 5 jan"
      match?([_, _], words) and month_word?(words) ->
        yearly_from_words(words)

      # "every 3 days", "every 2 weeks on mon"
      match?({:ok, _}, parse_count(first)) and rest != [] ->
        {:ok, n} = parse_count(first)
        parse_every_n(n, rest, today)

      # "every 2nd tue", "every last fri (of the month)"
      Map.has_key?(@nth, first) and rest != [] and Map.has_key?(@weekdays, hd(rest)) ->
        nth_weekday_rule(1, first, rest)

      # "every 15th", "every 1st"
      rest == [] and match?({:ok, _}, parse_day(first)) ->
        {:ok, day} = parse_day(first)
        {:ok, monthly_day(1, day)}

      # "every mon, wed and fri"
      true ->
        weekly_days(1, words)
    end
  end

  defp parse_every(_words, _today), do: :error

  defp parse_every_n(n, [unit], today) do
    case Map.fetch(@units, unit) do
      {:ok, "day"} -> {:ok, daily(n)}
      {:ok, "week"} -> {:ok, weekly(n, [Date.day_of_week(today)])}
      {:ok, "month"} -> {:ok, monthly_day(n, today.day)}
      :error when unit in ["year", "years"] and n == 1 -> {:ok, yearly(today)}
      _ -> weekly_days(n, [unit])
    end
  end

  defp parse_every_n(n, [unit, "on" | rest], today) do
    case Map.fetch(@units, unit) do
      {:ok, "week"} -> weekly_days(n, rest)
      {:ok, "month"} -> parse_every_months(n, rest, today)
      _ -> :error
    end
  end

  # "every other mon, thu"
  defp parse_every_n(n, words, _today), do: weekly_days(n, words)

  # After "every N months on": "the 15th", "the last day", "the 2nd tue".
  defp parse_every_months(n, ["the" | rest], today), do: parse_every_months(n, rest, today)
  defp parse_every_months(n, ["last", "day"], _today), do: {:ok, monthly_day(n, -1)}

  defp parse_every_months(n, [day], _today) do
    with {:ok, day} <- parse_day(day), do: {:ok, monthly_day(n, day)}
  end

  defp parse_every_months(n, [nth | rest], _today) when is_map_key(@nth, nth),
    do: nth_weekday_rule(n, nth, rest)

  defp parse_every_months(_n, _words, _today), do: :error

  defp nth_weekday_rule(n, nth, [day | of_month]) do
    with true <- of_month in [[], ["of", "the", "month"], ["of", "month"]],
         {:ok, weekday} <- Map.fetch(@weekdays, day) do
      {:ok,
       %{"type" => "monthly_weekday", "every" => n, "week" => @nth[nth], "weekday" => weekday}}
    else
      _ -> :error
    end
  end

  # "mon , wed and fri" -> weekly rule on those days.
  defp weekly_days(n, words) do
    days =
      words
      |> Enum.reject(&(&1 in [",", "and", "&"]))
      |> Enum.map(&Map.fetch(@weekdays, &1))

    if days != [] and Enum.all?(days, &match?({:ok, _}, &1)),
      do: {:ok, weekly(n, days |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort())},
      else: :error
  end

  defp month_word?([a, b]), do: Map.has_key?(@months, a) or Map.has_key?(@months, b)

  defp yearly_from_words([a, b]) do
    {month_word, day_word} = if Map.has_key?(@months, a), do: {a, b}, else: {b, a}

    with {:ok, day} <- parse_day(day_word),
         {:ok, _} <- Date.new(2024, @months[month_word], day) do
      {:ok, %{"type" => "yearly", "month" => @months[month_word], "day" => day}}
    else
      _ -> :error
    end
  end

  defp daily(n), do: %{"type" => "daily", "every" => n}
  defp weekly(n, days), do: %{"type" => "weekly", "every" => n, "days" => days}
  defp monthly_day(n, day), do: %{"type" => "monthly_day", "every" => n, "day" => day}
  defp yearly(today), do: %{"type" => "yearly", "month" => today.month, "day" => today.day}

  ## Small helpers

  defp next_weekday(today, weekday) do
    ahead = Integer.mod(weekday - Date.day_of_week(today), 7)
    Date.add(today, if(ahead == 0, do: 7, else: ahead))
  end

  defp shift(date, n, "day"), do: Date.add(date, n)
  defp shift(date, n, "week"), do: Date.add(date, 7 * n)
  defp shift(date, n, "month"), do: Date.shift(date, month: n)

  defp parse_int(text) do
    case Integer.parse(text) do
      {n, ""} -> {:ok, n}
      _ -> :error
    end
  end

  # A repeat count: "2", "two"... "other" is handled by the caller.
  defp parse_count(text) do
    words = %{"one" => 1, "two" => 2, "three" => 3, "four" => 4, "five" => 5, "six" => 6}

    case Map.fetch(words, text) do
      {:ok, n} -> {:ok, n}
      :error -> with {:ok, n} when n > 0 <- parse_int(text), do: {:ok, n}, else: (_ -> :error)
    end
  end

  # "15", "15th", "1st", "22nd", "3rd" -> 1..31
  defp parse_day(text) do
    case Regex.run(~r/^(\d{1,2})(st|nd|rd|th)?$/, text) do
      [_, d | _] ->
        day = String.to_integer(d)
        if day in 1..31, do: {:ok, day}, else: :error

      nil ->
        :error
    end
  end
end
