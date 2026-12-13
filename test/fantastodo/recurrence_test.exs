defmodule Fantastodo.RecurrenceTest do
  use ExUnit.Case, async: true

  alias Fantastodo.Recurrence

  # 2026-12-12 is a Saturday.
  @sat ~D[2026-12-12]

  describe "validate/1" do
    test "accepts rules and converts form strings" do
      assert {:ok, %{"type" => "daily", "every" => 2}} =
               Recurrence.validate(%{"type" => "daily", "every" => "2", "junk" => 1})

      assert {:ok, %{"days" => [1, 3]}} =
               Recurrence.validate(%{"type" => "weekly", "every" => 1, "days" => ["1", "3"]})
    end

    test "rejects bad rules" do
      assert :error = Recurrence.validate(%{"type" => "weekly", "every" => 1, "days" => []})
      assert :error = Recurrence.validate(%{"type" => "monthly_day", "every" => 1, "day" => 32})
      assert :error = Recurrence.validate(%{"type" => "daily", "every" => 0})
      assert :error = Recurrence.validate(%{"type" => "hourly"})
      assert :error = Recurrence.validate(nil)
    end
  end

  describe "next_date/3" do
    test "daily rolls past today when overdue" do
      rule = %{"type" => "daily", "every" => 1}
      assert Recurrence.next_date(rule, @sat, @sat) == ~D[2026-12-13]
      assert Recurrence.next_date(rule, ~D[2026-12-01], @sat) == ~D[2026-12-13]
      # Finished early: the next one after the due date.
      assert Recurrence.next_date(rule, ~D[2026-12-15], @sat) == ~D[2026-12-16]
    end

    test "every 3 days stays on the cycle" do
      rule = %{"type" => "daily", "every" => 3}
      assert Recurrence.next_date(rule, ~D[2026-12-10], @sat) == ~D[2026-12-13]
      assert Recurrence.next_date(rule, ~D[2026-12-09], @sat) == ~D[2026-12-15]
    end

    test "weekly on several days" do
      rule = %{"type" => "weekly", "every" => 1, "days" => [1, 4]}
      # Saturday -> Monday
      assert Recurrence.next_date(rule, @sat, @sat) == ~D[2026-12-14]
      assert Recurrence.next_date(rule, ~D[2026-12-14], ~D[2026-12-14]) == ~D[2026-12-17]
    end

    test "every other week keeps the due date's cycle" do
      rule = %{"type" => "weekly", "every" => 2, "days" => [2]}
      # Due Tue Dec 8, done on time: Dec 22.
      assert Recurrence.next_date(rule, ~D[2026-12-08], ~D[2026-12-08]) == ~D[2026-12-22]
      # Done late on Wed Dec 23: still on the cycle, Jan 5.
      assert Recurrence.next_date(rule, ~D[2026-12-08], ~D[2026-12-23]) == ~D[2027-01-05]
    end

    test "monthly on a day clamps to the month end" do
      rule = %{"type" => "monthly_day", "every" => 1, "day" => 31}
      assert Recurrence.next_date(rule, ~D[2027-01-31], ~D[2027-01-31]) == ~D[2027-02-28]
      assert Recurrence.next_date(rule, ~D[2027-02-28], ~D[2027-02-28]) == ~D[2027-03-31]
    end

    test "last day of the month" do
      rule = %{"type" => "monthly_day", "every" => 1, "day" => -1}
      assert Recurrence.next_date(rule, ~D[2026-12-31], ~D[2026-12-31]) == ~D[2027-01-31]
      assert Recurrence.next_date(rule, ~D[2027-01-31], ~D[2027-01-31]) == ~D[2027-02-28]
    end

    test "every 3 months" do
      rule = %{"type" => "monthly_day", "every" => 3, "day" => 15}
      assert Recurrence.next_date(rule, ~D[2026-12-15], ~D[2026-12-15]) == ~D[2027-03-15]
    end

    test "nth weekday of the month" do
      second_tue = %{"type" => "monthly_weekday", "every" => 1, "week" => 2, "weekday" => 2}
      assert Recurrence.next_date(second_tue, ~D[2026-12-08], ~D[2026-12-08]) == ~D[2027-01-12]

      last_fri = %{"type" => "monthly_weekday", "every" => 1, "week" => -1, "weekday" => 5}
      assert Recurrence.next_date(last_fri, ~D[2026-12-25], ~D[2026-12-25]) == ~D[2027-01-29]
    end

    test "yearly, including Feb 29" do
      rule = %{"type" => "yearly", "month" => 3, "day" => 14}
      assert Recurrence.next_date(rule, ~D[2026-03-14], @sat) == ~D[2027-03-14]

      leap = %{"type" => "yearly", "month" => 2, "day" => 29}
      assert Recurrence.next_date(leap, ~D[2028-02-29], ~D[2028-02-29]) == ~D[2029-02-28]
    end

    test "after completion counts from today" do
      rule = %{"type" => "after_completion", "every" => 2, "unit" => "week"}
      assert Recurrence.next_date(rule, ~D[2026-11-01], @sat) == ~D[2026-12-26]

      monthly = %{"type" => "after_completion", "every" => 1, "unit" => "month"}
      assert Recurrence.next_date(monthly, nil, ~D[2027-01-31]) == ~D[2027-02-28]
    end

    test "no due date yet gives the first occurrence from today" do
      rule = %{"type" => "weekly", "every" => 1, "days" => [6]}
      assert Recurrence.next_date(rule, nil, @sat) == @sat
    end
  end

  test "describe/1" do
    assert Recurrence.describe(%{"type" => "daily", "every" => 1}) == "every day"

    assert Recurrence.describe(%{"type" => "weekly", "every" => 2, "days" => [4, 1]}) ==
             "every 2 weeks on Mon, Thu"

    assert Recurrence.describe(%{"type" => "weekly", "every" => 1, "days" => [1, 2, 3, 4, 5]}) ==
             "every week on weekdays"

    assert Recurrence.describe(%{"type" => "monthly_day", "every" => 1, "day" => 1}) ==
             "every month on the 1st"

    assert Recurrence.describe(%{
             "type" => "monthly_weekday",
             "every" => 1,
             "week" => -1,
             "weekday" => 5
           }) == "every month on the last Fri"

    assert Recurrence.describe(%{"type" => "after_completion", "every" => 3, "unit" => "day"}) ==
             "3 days after done"
  end
end
