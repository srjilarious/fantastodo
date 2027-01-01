defmodule FantastodoWeb.Api.ApiJSON do
  @moduledoc "JSON shapes for the API (see docs/api.md)."

  alias Fantastodo.Accounts.User
  alias Fantastodo.Recurrence

  def user(%User{} = user) do
    %{
      id: user.id,
      email: user.email,
      display_name: User.display_name(user),
      timezone: User.timezone(user),
      status_cycle: user.status_cycle,
      auto_reminder_minutes: user.auto_reminder_minutes,
      light_theme: user.light_theme,
      dark_theme: user.dark_theme,
      ai_sort: User.ai_configured?(user),
      today: User.today(user)
    }
  end

  def member(%{user: user, role: role}) do
    %{id: user.id, display_name: User.display_name(user), email: user.email, role: role}
  end

  @doc "A list tree node: the list, its open count, role and children."
  def tree_node(%{list: list, children: children}, counts, role_fun) do
    list
    |> list(role_fun.(list))
    |> Map.merge(%{
      open_count: Map.get(counts, list.id, 0),
      children: Enum.map(children, &tree_node(&1, counts, role_fun))
    })
  end

  def list(list, role \\ nil) do
    %{
      id: list.id,
      name: list.name,
      kind: list.kind,
      color: list.color,
      inbox: list.inbox,
      collapsed: list.collapsed,
      parent_id: list.parent_id,
      owner_id: list.user_id,
      role: role
    }
  end

  def section(section) do
    %{
      id: section.id,
      list_id: section.list_id,
      name: section.name,
      collapsed: section.collapsed
    }
  end

  def item(item) do
    base = %{
      id: item.id,
      list_id: item.list_id,
      section_id: item.section_id,
      title: item.title,
      body: item.body,
      status: item.status,
      priority: item.priority,
      quantity: item.quantity,
      times_added: item.times_added,
      due_date: item.due_date,
      due_time: item.due_time && Time.to_iso8601(item.due_time) |> String.slice(0, 5),
      recurrence: item.recurrence,
      recurrence_text: item.recurrence && Recurrence.describe(item.recurrence),
      recurrence_needs_review: item.recurrence == nil and item.todoist_recurrence != nil,
      assignee_id: item.assignee_id,
      ai_sort: item.ai_sort,
      completed_at: item.completed_at,
      inserted_at: item.inserted_at,
      updated_at: item.updated_at
    }

    case item.list do
      %Fantastodo.Todos.List{} = list ->
        Map.merge(base, %{list_name: list.name, list_kind: list.kind})

      _ ->
        base
    end
  end

  def reminder(reminder) do
    %{
      id: reminder.id,
      item_id: reminder.item_id,
      kind: reminder.kind,
      offset_minutes: reminder.offset_minutes,
      at: reminder.at,
      fire_at: reminder.fire_at,
      sent: reminder.sent_at != nil
    }
  end

  def event(event) do
    %{
      id: event.id,
      kind: event.kind,
      data: event.data,
      user: event.user && User.display_name(event.user),
      inserted_at: event.inserted_at
    }
  end

  def device(device) do
    %{
      id: device.id,
      provider: device.provider,
      name: device.name,
      inserted_at: device.inserted_at
    }
  end

  def tokens(tokens), do: Map.put(tokens, :token_type, "Bearer")

  @doc "Changeset errors as `%{field => [message]}`."
  def errors(%Ecto.Changeset{} = changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
