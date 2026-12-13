defmodule Fantastodo.Reminders do
  @moduledoc """
  Reminders on items, delivered as push notifications.

  Each reminder stores its computed send time (`fire_at`, UTC). A
  once-a-minute Oban cron job (`Fantastodo.Reminders.SweepWorker`) claims
  the reminders that are due and queues one
  `Fantastodo.Reminders.DeliverWorker` job each. Whenever an item's due
  date or time changes (including a repeating item rolling forward),
  `reschedule_item/1` recomputes its reminders.

  A reminder whose send time is already past when it's computed is marked
  sent straight away, so editing or importing old items never sends a burst
  of stale notifications.
  """
  import Ecto.Query, warn: false

  alias Fantastodo.Accounts.{Scope, User}
  alias Fantastodo.Reminders.Reminder
  alias Fantastodo.Repo
  alias Fantastodo.Todos
  alias Fantastodo.Todos.Item

  # Reminders more than this late (server down, etc.) are dropped unsent.
  @max_lateness_seconds 3600

  @doc "The scope user's reminders on an item, soonest first."
  def list_reminders(%Scope{user: user} = scope, %Item{} = item) do
    item = Todos.get_item!(scope, item.id)

    Repo.all(
      from r in Reminder,
        where: r.item_id == ^item.id and r.user_id == ^user.id,
        order_by: [asc_nulls_last: r.fire_at, asc: r.inserted_at]
    )
  end

  @doc """
  Adds a reminder: `%{"kind" => "relative", "offset_minutes" => 30}` or
  `%{"kind" => "absolute", "at" => ~U[...]}`.
  """
  def create_reminder(%Scope{user: user} = scope, %Item{} = item, attrs) do
    item = Todos.get_item!(scope, item.id)

    changeset = Reminder.changeset(%Reminder{item_id: item.id, user_id: user.id}, attrs)

    with {:ok, reminder} <- Ecto.Changeset.apply_action(changeset, :insert) do
      changeset
      |> put_schedule(reminder, item, user, DateTime.utc_now(:second))
      |> Repo.insert()
      |> tap_broadcast(item)
    end
  end

  def delete_reminder(%Scope{user: user}, id) do
    case Repo.get_by(Reminder, id: id, user_id: user.id) do
      nil ->
        {:error, :not_found}

      reminder ->
        item = Repo.get!(Item, reminder.item_id)
        Repo.delete(reminder) |> tap_broadcast(item)
    end
  end

  defp tap_broadcast({:ok, _} = result, item) do
    Phoenix.PubSub.broadcast(
      Fantastodo.PubSub,
      "list:#{item.list_id}",
      {:list_changed, item.list_id}
    )

    result
  end

  defp tap_broadcast(error, _item), do: error

  @doc """
  Adds the user's automatic reminder (`auto_reminder_minutes` before the due
  time) when an item has a due time and no reminder of theirs yet.
  """
  def maybe_add_auto_reminder(%User{auto_reminder_minutes: nil}, _item), do: :ok
  def maybe_add_auto_reminder(_user, %Item{due_time: nil}), do: :ok

  def maybe_add_auto_reminder(%User{} = user, %Item{} = item) do
    exists? =
      Repo.exists?(from r in Reminder, where: r.item_id == ^item.id and r.user_id == ^user.id)

    if not exists? do
      %Reminder{item_id: item.id, user_id: user.id, kind: :relative}
      |> Ecto.Changeset.change(offset_minutes: user.auto_reminder_minutes)
      |> then(fn changeset ->
        reminder = Ecto.Changeset.apply_changes(changeset)
        put_schedule(changeset, reminder, item, user, DateTime.utc_now(:second))
      end)
      |> Repo.insert!()
    end

    :ok
  end

  @doc "Inserts a reminder from an import. Past ones are marked sent."
  def import_reminder!(%User{} = user, %Item{} = item, attrs) do
    reminder = struct(%Reminder{item_id: item.id, user_id: user.id}, attrs)

    reminder
    |> Ecto.Changeset.change()
    |> put_schedule(reminder, item, user, DateTime.utc_now(:second))
    |> Repo.insert!()
  end

  @doc """
  Recomputes every reminder on an item after its due date or time changed.
  Reminders that move get sent again (or are skipped if now in the past).
  """
  def reschedule_item(item_id) do
    item = Repo.get!(Item, item_id)
    now = DateTime.utc_now(:second)

    Repo.all(from r in Reminder, where: r.item_id == ^item_id, preload: [:user])
    |> Enum.each(fn reminder ->
      reminder
      |> Ecto.Changeset.change()
      |> put_schedule(reminder, item, reminder.user, now)
      |> Repo.update!()
    end)
  end

  # Sets fire_at, and resets sent_at when the time moved.
  defp put_schedule(changeset, reminder, item, user, now) do
    fire_at = fire_at(reminder, item, User.timezone(user))

    if fire_at == reminder.fire_at and reminder.id != nil do
      changeset
    else
      sent_at = if fire_at && DateTime.compare(fire_at, now) != :gt, do: now, else: nil
      Ecto.Changeset.change(changeset, fire_at: fire_at, sent_at: sent_at)
    end
  end

  @doc """
  When a reminder should go off (UTC), or nil if it can't yet (a relative
  reminder on an item with no due date).
  """
  def fire_at(%Reminder{kind: :absolute, at: at}, _item, _timezone), do: at
  def fire_at(%Reminder{kind: :relative}, %Item{due_date: nil}, _timezone), do: nil

  def fire_at(%Reminder{kind: :relative, offset_minutes: offset}, %Item{} = item, timezone) do
    local = NaiveDateTime.new!(item.due_date, item.due_time || Reminder.default_time())

    utc =
      case DateTime.from_naive(local, timezone) do
        {:ok, dt} -> dt
        {:ambiguous, first, _second} -> first
        {:gap, _before, just_after} -> just_after
      end
      |> DateTime.shift_zone!("Etc/UTC")
      |> DateTime.truncate(:second)

    DateTime.add(utc, -(offset || 0) * 60, :second)
  end

  @doc """
  Claims the reminders due by `now` and returns them. Each is marked sent
  in the same statement, so two nodes never send the same one. Reminders
  more than an hour late are claimed but left out of the result.
  """
  def claim_due(now \\ DateTime.utc_now(:second)) do
    due_ids =
      from(r in Reminder,
        join: i in Item,
        on: i.id == r.item_id,
        where: is_nil(r.sent_at) and r.fire_at <= ^now and i.status != :done,
        select: r.id
      )

    {_count, claimed} =
      Repo.update_all(
        from(r in Reminder, where: r.id in subquery(due_ids) and is_nil(r.sent_at), select: r),
        set: [sent_at: now]
      )

    Enum.filter(claimed, &(DateTime.diff(now, &1.fire_at) <= @max_lateness_seconds))
  end

  @doc "Sends one reminder's notification. Skips items finished meanwhile."
  def deliver(reminder_id) do
    with %Reminder{} = reminder <- Repo.get(Reminder, reminder_id),
         reminder = Repo.preload(reminder, [:user, item: :list]),
         %Item{status: status} = item when status != :done <- reminder.item do
      Fantastodo.Push.notify(reminder.user_id, notification(item, reminder.user))
    end

    :ok
  end

  @doc "The push payload for an item's reminder."
  def notification(%Item{} = item, %User{} = user) do
    today = User.today(user)

    due =
      case item.due_date do
        nil ->
          nil

        ^today ->
          "Today"

        date ->
          if Date.diff(date, today) == 1,
            do: "Tomorrow",
            else: Calendar.strftime(date, "%a %b %-d")
      end

    due = if due && item.due_time, do: "#{due} #{format_time(item.due_time)}", else: due

    %{
      "title" => item.title,
      "body" => [due, item.list.name] |> Enum.reject(&is_nil/1) |> Enum.join(" · "),
      "url" => "/lists/#{item.list_id}/items/#{item.id}",
      "tag" => "item:#{item.id}"
    }
  end

  defp format_time(time), do: Calendar.strftime(time, "%-I:%M %p")
end
