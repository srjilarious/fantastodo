defmodule Fantastodo.RemindersTest do
  use Fantastodo.DataCase, async: true

  import Fantastodo.AccountsFixtures

  alias Fantastodo.{Accounts, Reminders, Todos}
  alias Fantastodo.Accounts.{Scope, User}
  alias Fantastodo.Reminders.Reminder

  setup do
    {:ok, user} =
      Accounts.update_user_preferences(user_fixture(), %{
        timezone: "America/Chicago",
        auto_reminder_minutes: nil
      })

    scope = Scope.for_user(user)
    %{scope: scope, inbox: Todos.get_or_create_inbox(scope)}
  end

  defp future_date(days), do: Date.add(Date.utc_today(), days)

  describe "fire_at/3" do
    test "relative reminders count back from the due time in the user's zone" do
      item = %Todos.Item{due_date: ~D[2027-07-01], due_time: ~T[09:00:00]}
      reminder = %Reminder{kind: :relative, offset_minutes: 15}
      # Chicago is UTC-5 in July.
      assert Reminders.fire_at(reminder, item, "America/Chicago") == ~U[2027-07-01 13:45:00Z]
    end

    test "date-only items use 9:00, and no date means no time" do
      reminder = %Reminder{kind: :relative, offset_minutes: 0}

      assert Reminders.fire_at(reminder, %Todos.Item{due_date: ~D[2027-01-10]}, "Etc/UTC") ==
               ~U[2027-01-10 09:00:00Z]

      assert Reminders.fire_at(reminder, %Todos.Item{due_date: nil}, "Etc/UTC") == nil
    end
  end

  test "creating, rescheduling and deleting", %{scope: scope, inbox: inbox} do
    {:ok, item} =
      Todos.create_item(scope, inbox, %{"title" => "Call", "due_date" => future_date(3)})

    {:ok, reminder} =
      Reminders.create_reminder(scope, item, %{"kind" => "relative", "offset_minutes" => "60"})

    assert reminder.fire_at
    assert reminder.sent_at == nil

    {:ok, _} = Todos.update_item(scope, item, %{"due_date" => future_date(5)})
    [moved] = Reminders.list_reminders(scope, item)
    assert DateTime.diff(moved.fire_at, reminder.fire_at, :day) == 2

    assert {:ok, _} = Reminders.delete_reminder(scope, moved.id)
    assert Reminders.list_reminders(scope, item) == []
  end

  test "a reminder already in the past is marked sent", %{scope: scope, inbox: inbox} do
    {:ok, item} = Todos.create_item(scope, inbox, %{"title" => "Old", "due_date" => "2020-01-01"})

    {:ok, reminder} =
      Reminders.create_reminder(scope, item, %{"kind" => "relative", "offset_minutes" => 0})

    assert reminder.sent_at
  end

  test "the automatic reminder is added when an item gets a time", %{scope: scope, inbox: inbox} do
    {:ok, user} = Accounts.update_user_preferences(scope.user, %{auto_reminder_minutes: 10})
    scope = Scope.for_user(user)

    {:ok, untimed} =
      Todos.create_item(scope, inbox, %{"title" => "A", "due_date" => future_date(1)})

    assert Reminders.list_reminders(scope, untimed) == []

    {:ok, _} = Todos.update_item(scope, untimed, %{"due_time" => "10:00"})
    assert [%{kind: :relative, offset_minutes: 10}] = Reminders.list_reminders(scope, untimed)

    {:ok, timed} =
      Todos.create_item(scope, inbox, %{
        "title" => "B",
        "due_date" => future_date(1),
        "due_time" => "08:00"
      })

    assert [%{offset_minutes: 10}] = Reminders.list_reminders(scope, timed)
  end

  describe "claim_due/1" do
    test "claims due reminders once and drops very late ones", %{scope: scope, inbox: inbox} do
      {:ok, item} =
        Todos.create_item(scope, inbox, %{"title" => "X", "due_date" => future_date(1)})

      {:ok, done} =
        Todos.create_item(scope, inbox, %{"title" => "Y", "due_date" => future_date(1)})

      {:ok, _} = Todos.set_status(scope, done, :done)

      now = DateTime.utc_now(:second)

      insert = fn item, fire_at ->
        Repo.insert!(%Reminder{
          item_id: item.id,
          user_id: scope.user.id,
          kind: :absolute,
          at: fire_at,
          fire_at: fire_at
        })
      end

      due = insert.(item, DateTime.add(now, -60))
      late = insert.(item, DateTime.add(now, -2 * 3600))
      _future = insert.(item, DateTime.add(now, 3600))
      _finished = insert.(done, DateTime.add(now, -60))

      assert [claimed] = Reminders.claim_due(now)
      assert claimed.id == due.id
      assert Repo.get!(Reminder, late.id).sent_at
      assert Reminders.claim_due(now) == []
    end
  end

  test "repeating items move their reminders forward", %{scope: scope, inbox: inbox} do
    today = User.today(scope.user)

    {:ok, item} =
      Todos.create_item(scope, inbox, %{
        "title" => "Water plants",
        "due_date" => today,
        "due_time" => "23:59",
        "recurrence" => %{"type" => "daily", "every" => 1}
      })

    {:ok, reminder} =
      Reminders.create_reminder(scope, item, %{"kind" => "relative", "offset_minutes" => 0})

    {:ok, item} = Todos.set_status(scope, item, :done)
    assert item.status == :todo
    assert item.due_date == Date.add(today, 1)

    [moved] = Reminders.list_reminders(scope, item)
    assert DateTime.diff(moved.fire_at, reminder.fire_at, :hour) == 24
    assert moved.sent_at == nil
  end

  test "changing the repeat rule moves the date onto the schedule", %{scope: scope, inbox: inbox} do
    {:ok, item} =
      Todos.create_item(scope, inbox, %{"title" => "Meet", "due_date" => ~D[2030-01-03]})

    # The 2nd Tuesday on or after Jan 3 2030 is Jan 8.
    rule = %{"type" => "monthly_weekday", "every" => 1, "week" => 2, "weekday" => 2}
    {:ok, item} = Todos.update_item(scope, item, %{"recurrence" => rule})
    assert item.due_date == ~D[2030-01-08]
  end

  test "notification/2 describes the item", %{scope: scope, inbox: inbox} do
    today = User.today(scope.user)

    {:ok, item} =
      Todos.create_item(scope, inbox, %{
        "title" => "Pay",
        "due_date" => today,
        "due_time" => "17:00"
      })

    item = Todos.get_item!(scope, item.id)

    assert %{"title" => "Pay", "body" => "Today 5:00 PM · Inbox", "url" => url} =
             Reminders.notification(item, scope.user)

    assert url == "/lists/#{inbox.id}/items/#{item.id}"
  end
end
