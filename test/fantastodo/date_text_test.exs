defmodule Fantastodo.DateTextTest do
  use ExUnit.Case, async: true

  alias Fantastodo.DateText

  # 2026-12-12 is a Saturday.
  @today ~D[2026-12-12]

  defp rule(text) do
    case DateText.parse_recurrence(text, @today) do
      {:ok, rule, _time} -> rule
      :error -> :error
    end
  end

  describe "parse_recurrence/2" do
    test "simple intervals" do
      assert rule("every day") == %{"type" => "daily", "every" => 1}
      assert rule("daily") == %{"type" => "daily", "every" => 1}
      assert rule("every 3 days") == %{"type" => "daily", "every" => 3}
      assert rule("every other day") == %{"type" => "daily", "every" => 2}
      assert rule("every week") == %{"type" => "weekly", "every" => 1, "days" => [6]}
      assert rule("every 2 weeks") == %{"type" => "weekly", "every" => 2, "days" => [6]}
      assert rule("every month") == %{"type" => "monthly_day", "every" => 1, "day" => 12}
      assert rule("every year") == %{"type" => "yearly", "month" => 12, "day" => 12}
    end

    test "weekdays" do
      assert rule("every monday") == %{"type" => "weekly", "every" => 1, "days" => [1]}

      assert rule("every mon, wed and fri") ==
               %{"type" => "weekly", "every" => 1, "days" => [1, 3, 5]}

      assert rule("every weekday") == %{
               "type" => "weekly",
               "every" => 1,
               "days" => [1, 2, 3, 4, 5]
             }

      assert rule("every weekend") == %{"type" => "weekly", "every" => 1, "days" => [6, 7]}
      assert rule("every other tue") == %{"type" => "weekly", "every" => 2, "days" => [2]}

      assert rule("every 2 weeks on mon, thu") ==
               %{"type" => "weekly", "every" => 2, "days" => [1, 4]}

      assert rule("Every Week on Sunday") == %{"type" => "weekly", "every" => 1, "days" => [7]}
    end

    test "monthly forms" do
      assert rule("every 15th") == %{"type" => "monthly_day", "every" => 1, "day" => 15}
      assert rule("every 1st") == %{"type" => "monthly_day", "every" => 1, "day" => 1}

      assert rule("every month on the 3rd") == %{
               "type" => "monthly_day",
               "every" => 1,
               "day" => 3
             }

      assert rule("every last day") == %{"type" => "monthly_day", "every" => 1, "day" => -1}

      assert rule("every 2nd tue") ==
               %{"type" => "monthly_weekday", "every" => 1, "week" => 2, "weekday" => 2}

      assert rule("every last fri of the month") ==
               %{"type" => "monthly_weekday", "every" => 1, "week" => -1, "weekday" => 5}

      assert rule("every 3 months on the 1st") ==
               %{"type" => "monthly_day", "every" => 3, "day" => 1}
    end

    test "yearly on a date" do
      assert rule("every jan 5") == %{"type" => "yearly", "month" => 1, "day" => 5}
      assert rule("every 14 march") == %{"type" => "yearly", "month" => 3, "day" => 14}
    end

    test "after completion" do
      after_3 = %{"type" => "after_completion", "every" => 3, "unit" => "day"}
      assert rule("every! 3 days") == after_3
      assert rule("every 3 days!") == after_3
      assert rule("after 3 days") == after_3

      assert rule("every! week") ==
               %{"type" => "after_completion", "every" => 1, "unit" => "week"}
    end

    test "a trailing time" do
      assert {:ok, %{"type" => "daily"}, ~T[09:00:00]} =
               DateText.parse_recurrence("every day at 9am", @today)

      assert {:ok, %{"days" => [1]}, ~T[17:30:00]} =
               DateText.parse_recurrence("every mon at 17:30", @today)
    end

    test "unknown phrases" do
      assert rule("every blue moon") == :error
      assert rule("every 2 hours") == :error
      assert rule("every day starting tomorrow") == :error
      assert rule("sometimes") == :error
    end
  end

  describe "parse_date/2" do
    test "relative words" do
      assert DateText.parse_date("today", @today) == {:ok, @today}
      assert DateText.parse_date("Tomorrow", @today) == {:ok, ~D[2026-12-13]}
      assert DateText.parse_date("mon", @today) == {:ok, ~D[2026-12-14]}
      # Today is Saturday, so "saturday" means next week.
      assert DateText.parse_date("sat", @today) == {:ok, ~D[2026-12-19]}
      assert DateText.parse_date("next week", @today) == {:ok, ~D[2026-12-14]}
      assert DateText.parse_date("next month", @today) == {:ok, ~D[2027-01-01]}
      assert DateText.parse_date("in 3 days", @today) == {:ok, ~D[2026-12-15]}
      assert DateText.parse_date("in 2 weeks", @today) == {:ok, ~D[2026-12-26]}
    end

    test "calendar dates" do
      assert DateText.parse_date("dec 25", @today) == {:ok, ~D[2026-12-25]}
      assert DateText.parse_date("25 dec", @today) == {:ok, ~D[2026-12-25]}
      # Already past this year: next year.
      assert DateText.parse_date("jan 5", @today) == {:ok, ~D[2027-01-05]}
      assert DateText.parse_date("jan 5 2028", @today) == {:ok, ~D[2028-01-05]}
      assert DateText.parse_date("1/5", @today) == {:ok, ~D[2027-01-05]}
      assert DateText.parse_date("2027-03-01", @today) == {:ok, ~D[2027-03-01]}
      assert DateText.parse_date("feb 30", @today) == :error
      assert DateText.parse_date("milk", @today) == :error
    end
  end

  test "parse_time/1" do
    assert DateText.parse_time("9am") == {:ok, ~T[09:00:00]}
    assert DateText.parse_time("9:30 PM") == {:ok, ~T[21:30:00]}
    assert DateText.parse_time("12am") == {:ok, ~T[00:00:00]}
    assert DateText.parse_time("17:05") == {:ok, ~T[17:05:00]}
    assert DateText.parse_time("noon") == {:ok, ~T[12:00:00]}
    assert DateText.parse_time("25:00") == :error
    assert DateText.parse_time("9") == :error
  end

  describe "extract/2" do
    test "a date at the end" do
      assert DateText.extract("call mom tomorrow", @today) ==
               {"call mom", %{"due_date" => ~D[2026-12-13]}}

      assert DateText.extract("dentist on dec 20", @today) ==
               {"dentist", %{"due_date" => ~D[2026-12-20]}}
    end

    test "date and time in either order" do
      expected = {"pay rent", %{"due_date" => ~D[2026-12-14], "due_time" => ~T[09:00:00]}}
      assert DateText.extract("pay rent mon at 9am", @today) == expected
      assert DateText.extract("pay rent 9am mon", @today) == expected
    end

    test "a time alone means today" do
      assert DateText.extract("dinner at 6pm", @today) ==
               {"dinner", %{"due_date" => @today, "due_time" => ~T[18:00:00]}}
    end

    test "a repeat phrase sets the rule and the first date" do
      {title, attrs} = DateText.extract("take out trash every tue at 7pm", @today)
      assert title == "take out trash"
      assert attrs["recurrence"] == %{"type" => "weekly", "every" => 1, "days" => [2]}
      assert attrs["due_date"] == ~D[2026-12-15]
      assert attrs["due_time"] == ~T[19:00:00]
    end

    test "leaves plain text and keeps some title" do
      assert DateText.extract("buy milk", @today) == {"buy milk", %{}}
      assert DateText.extract("tomorrow", @today) == {"tomorrow", %{}}
      assert DateText.extract("weekly report", @today) == {"weekly report", %{}}
      assert DateText.extract("Plan May trip", @today) == {"Plan May trip", %{}}
    end
  end
end
