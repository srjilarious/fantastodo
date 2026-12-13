defmodule Fantastodo.Todos.TodoistImport do
  @moduledoc """
  One-time import of a user's active Todoist data (API v1).

    * Projects become lists, keeping nesting and order. The Todoist Inbox
      maps to the user's Inbox.
    * Sections map to sections.
    * Tasks become items. Todoist priorities are inverted (API 4 = P1), so
      they're flipped. Recurring due strings ("every 2 weeks on mon") are
      converted with `Fantastodo.DateText.parse_recurrence/2`; the original
      string stays in `todoist_recurrence`, and the item drawer flags the
      ones that couldn't be converted.
    * Reminders (relative and absolute; location reminders are skipped).
      Past ones are marked sent, so nothing fires for old data.
    * Subtasks are flattened into the same section, right after their
      parent, with "Subtask of: <parent>" added to the body.

  Every imported row keeps its `todoist_id`, so running the import again
  only adds what's new. The API token is used for the one request and never
  stored.
  """
  import Ecto.Query

  alias Fantastodo.Accounts.{Scope, User}
  alias Fantastodo.{DateText, Reminders, Repo}
  alias Fantastodo.Reminders.Reminder
  alias Fantastodo.Todos
  alias Fantastodo.Todos.{Item, ItemEvent, List, Section}

  @sync_url "https://api.todoist.com/api/v1/sync"

  @doc """
  Fetches projects, sections and active tasks with one full sync.
  Returns `{:ok, data}` or `{:error, message}`.
  """
  def fetch(token) when is_binary(token) do
    options =
      [
        url: @sync_url,
        auth: {:bearer, String.trim(token)},
        form: [
          sync_token: "*",
          resource_types: Jason.encode!(["projects", "sections", "items", "reminders"])
        ],
        retry: false,
        receive_timeout: 30_000
      ]
      |> Keyword.merge(Application.get_env(:fantastodo, :todoist_req_options, []))

    case Req.post(options) do
      {:ok, %Req.Response{status: 200, body: %{} = body}} ->
        {:ok, body}

      {:ok, %Req.Response{status: status}} when status in [401, 403] ->
        {:error,
         "Todoist rejected the token. Copy it again from Todoist Settings > Integrations > Developer."}

      {:ok, %Req.Response{status: 429}} ->
        {:error, "Todoist is rate limiting requests. Wait a few minutes and try again."}

      {:ok, %Req.Response{status: status}} ->
        {:error, "Todoist answered with HTTP #{status}."}

      {:error, exception} ->
        {:error, "Couldn't reach Todoist: #{Exception.message(exception)}"}
    end
  end

  @doc """
  Imports sync data for the scope's user. `progress` is called with a short
  message after each phase. Returns `{:ok, counts}`, where counts has
  `:lists`, `:sections`, `:items`, `:skipped` (already imported),
  `:reminders` and `:unconverted_repeats` (repeat strings the parser
  couldn't read).
  """
  def import_data(%Scope{} = scope, data, progress \\ fn _message -> :ok end) do
    inbox = Todos.get_or_create_inbox(scope)
    timezone = User.timezone(scope.user)

    result =
      Repo.transaction(
        fn ->
          {list_ids, list_count} = import_projects(scope, inbox, Map.get(data, "projects", []))
          progress.("Imported #{list_count} lists")

          {section_ids, section_count} = import_sections(list_ids, Map.get(data, "sections", []))
          progress.("Imported #{section_count} sections")

          {item_count, skipped} =
            import_items(scope, list_ids, section_ids, Map.get(data, "items", []), timezone)

          progress.("Imported #{item_count} items")

          reminder_count =
            import_reminders(scope.user, list_ids, Map.get(data, "reminders", []))

          progress.("Imported #{reminder_count} reminders")

          {_converted, unconverted} = convert_recurrences(scope, Map.values(list_ids))

          %{
            lists: list_count,
            sections: section_count,
            items: item_count,
            skipped: skipped,
            reminders: reminder_count,
            unconverted_repeats: unconverted
          }
        end,
        timeout: :infinity
      )

    Phoenix.PubSub.broadcast(Fantastodo.PubSub, "lists:#{scope.user.id}", :lists_changed)
    result
  end

  ## Projects -> lists

  defp import_projects(scope, inbox, projects) do
    user_id = scope.user.id
    projects = Enum.reject(projects, &(&1["is_deleted"] || &1["is_archived"]))

    existing =
      Repo.all(
        from l in List,
          where: l.user_id == ^user_id and not is_nil(l.todoist_id),
          select: {l.todoist_id, l.id}
      )
      |> Map.new()

    {inbox_projects, others} = Enum.split_with(projects, & &1["inbox_project"])

    # The Todoist Inbox always maps onto our Inbox.
    existing =
      Enum.reduce(inbox_projects, existing, fn project, acc ->
        if inbox.todoist_id == nil do
          Repo.update_all(from(l in List, where: l.id == ^inbox.id),
            set: [todoist_id: project["id"]]
          )
        end

        Map.put(acc, project["id"], inbox.id)
      end)

    base_position = top_level_base_position(user_id)

    others
    |> parents_first()
    |> Enum.reduce({existing, 0}, fn project, {ids, count} ->
      if Map.has_key?(ids, project["id"]) do
        {ids, count}
      else
        parent_id = Map.get(ids, project["parent_id"])

        position =
          if parent_id,
            do: order(project, "child_order"),
            else: base_position + order(project, "child_order")

        list =
          Repo.insert!(%List{
            user_id: user_id,
            parent_id: parent_id,
            name: String.slice(project["name"] || "Untitled", 0, 120),
            kind: :tasks,
            color: project["color"],
            position: position,
            todoist_id: project["id"]
          })

        {Map.put(ids, project["id"], list.id), count + 1}
      end
    end)
  end

  # Imported top-level lists go after the user's existing ones.
  defp top_level_base_position(user_id) do
    max =
      Repo.one(
        from l in List,
          where: l.user_id == ^user_id and is_nil(l.parent_id) and is_nil(l.todoist_id),
          select: max(l.position)
      )

    (max || 0) + 1
  end

  # Orders projects so every parent comes before its children.
  defp parents_first(projects) do
    ids = MapSet.new(projects, & &1["id"])

    depth = fn depth_fun, project, seen ->
      parent = project["parent_id"]

      if parent && MapSet.member?(ids, parent) && !MapSet.member?(seen, parent) do
        parent_project = Enum.find(projects, &(&1["id"] == parent))
        1 + depth_fun.(depth_fun, parent_project, MapSet.put(seen, parent))
      else
        0
      end
    end

    Enum.sort_by(projects, &{depth.(depth, &1, MapSet.new()), order(&1, "child_order")})
  end

  ## Sections

  defp import_sections(list_ids, sections) do
    sections = Enum.reject(sections, &(&1["is_deleted"] || &1["is_archived"]))
    list_uuids = Map.values(list_ids)

    existing =
      Repo.all(
        from s in Section,
          where: s.list_id in ^list_uuids and not is_nil(s.todoist_id),
          select: {s.todoist_id, s.id}
      )
      |> Map.new()

    sections
    |> Enum.sort_by(&order(&1, "section_order"))
    |> Enum.reduce({existing, 0}, fn section, {ids, count} ->
      list_id = Map.get(list_ids, section["project_id"])

      cond do
        Map.has_key?(ids, section["id"]) or list_id == nil ->
          {ids, count}

        true ->
          row =
            Repo.insert!(%Section{
              list_id: list_id,
              name: String.slice(section["name"] || "Untitled", 0, 120),
              position: order(section, "section_order"),
              todoist_id: section["id"]
            })

          {Map.put(ids, section["id"], row.id), count + 1}
      end
    end)
  end

  ## Tasks -> items

  defp import_items(scope, list_ids, section_ids, tasks, timezone) do
    user_id = scope.user.id
    tasks = Enum.reject(tasks, &(&1["is_deleted"] || &1["checked"]))
    by_id = Map.new(tasks, &{&1["id"], &1})
    list_uuids = Map.values(list_ids)

    existing =
      Repo.all(
        from i in Item,
          where: i.list_id in ^list_uuids and not is_nil(i.todoist_id),
          select: i.todoist_id
      )
      |> MapSet.new()

    tasks
    |> Enum.group_by(&{&1["project_id"], group_section(&1, by_id)})
    |> Enum.reduce({0, 0}, fn {{project_id, section_todoist_id}, group}, {count, skipped} ->
      list_id = Map.get(list_ids, project_id)
      section_id = Map.get(section_ids, section_todoist_id)

      if list_id == nil do
        {count, skipped + length(group)}
      else
        base = next_item_position(list_id, section_id)

        group
        |> flatten_subtasks()
        |> Enum.with_index(base)
        |> Enum.reduce({count, skipped}, fn {task, position}, {count, skipped} ->
          if MapSet.member?(existing, task["id"]) do
            {count, skipped + 1}
          else
            insert_item!(task, by_id, list_id, section_id, position, user_id, timezone)
            {count + 1, skipped}
          end
        end)
      end
    end)
  end

  # A subtask sits in its top-level parent's section, so the flattened
  # group stays together even if Todoist has them in different sections.
  defp group_section(task, by_id) do
    case root_task(task, by_id, 0) do
      nil -> task["section_id"]
      root -> root["section_id"]
    end
  end

  defp root_task(task, by_id, depth) do
    case Map.get(by_id, task["parent_id"]) do
      nil -> task
      _parent when depth > 50 -> task
      parent -> root_task(parent, by_id, depth + 1)
    end
  end

  # Roots in order, each followed by its subtasks (depth first).
  defp flatten_subtasks(group) do
    ids = MapSet.new(group, & &1["id"])

    children =
      Enum.group_by(group, &if(MapSet.member?(ids, &1["parent_id"]), do: &1["parent_id"]))

    walk = fn walk_fun, parent_id ->
      children
      |> Map.get(parent_id, [])
      |> Enum.sort_by(&order(&1, "child_order"))
      |> Enum.flat_map(fn task -> [task | walk_fun.(walk_fun, task["id"])] end)
    end

    walk.(walk, nil)
  end

  defp next_item_position(list_id, section_id) do
    query = from i in Item, where: i.list_id == ^list_id, select: max(i.position)

    query =
      if section_id,
        do: where(query, [i], i.section_id == ^section_id),
        else: where(query, [i], is_nil(i.section_id))

    (Repo.one(query) || -1) + 1
  end

  defp insert_item!(task, by_id, list_id, section_id, position, user_id, timezone) do
    {due_date, due_time} = parse_due(task["due"], timezone)
    due = task["due"] || %{}

    item =
      Repo.insert!(%Item{
        list_id: list_id,
        section_id: section_id,
        created_by_id: user_id,
        title: String.slice(task["content"] || "Untitled", 0, 500),
        body: body(task, by_id),
        priority: priority(task["priority"]),
        position: position,
        due_date: due_date,
        due_time: due_time,
        labels: task["labels"] || [],
        recurrence: if(due["is_recurring"], do: convert_recurrence(due["string"], due_date)),
        todoist_recurrence: if(due["is_recurring"], do: due["string"]),
        todoist_id: task["id"]
      })

    Repo.insert!(%ItemEvent{
      item_id: item.id,
      user_id: user_id,
      kind: :imported,
      data: %{"source" => "todoist", "todoist_id" => task["id"], "added_at" => task["added_at"]}
    })
  end

  @doc """
  Turns a Todoist repeat string into a rule, or nil if it can't be read.
  `due_date` stands in for "today" so "every week" lands on the due
  weekday.
  """
  def convert_recurrence(nil, _due_date), do: nil

  def convert_recurrence(text, due_date) do
    case DateText.parse_recurrence(text, due_date || Date.utc_today()) do
      {:ok, rule, _time} -> rule
      :error -> nil
    end
  end

  # Items imported before repeat conversion existed (or with strings the
  # parser has since learned): fill in the rule. Returns
  # {converted, still_unconverted}.
  defp convert_recurrences(_scope, list_ids) do
    Repo.all(
      from i in Item,
        where:
          i.list_id in ^list_ids and is_nil(i.recurrence) and not is_nil(i.todoist_recurrence)
    )
    |> Enum.reduce({0, 0}, fn item, {converted, unconverted} ->
      case convert_recurrence(item.todoist_recurrence, item.due_date) do
        nil ->
          {converted, unconverted + 1}

        rule ->
          Repo.update!(Ecto.Changeset.change(item, recurrence: rule))
          {converted + 1, unconverted}
      end
    end)
  end

  ## Reminders

  defp import_reminders(user, list_ids, reminders) do
    items_by_todoist_id =
      Repo.all(
        from i in Item,
          where: i.list_id in ^Map.values(list_ids) and not is_nil(i.todoist_id),
          select: {i.todoist_id, i}
      )
      |> Map.new()

    existing =
      Repo.all(
        from r in Reminder,
          where: r.user_id == ^user.id and not is_nil(r.todoist_id),
          select: r.todoist_id
      )
      |> MapSet.new()

    reminders
    |> Enum.reject(&(&1["is_deleted"] || MapSet.member?(existing, &1["id"])))
    |> Enum.count(fn reminder ->
      with %Item{} = item <- Map.get(items_by_todoist_id, reminder["item_id"]),
           {:ok, attrs} <- reminder_attrs(reminder, User.timezone(user)) do
        Reminders.import_reminder!(user, item, Map.put(attrs, :todoist_id, reminder["id"]))
        true
      else
        _ -> false
      end
    end)
  end

  defp reminder_attrs(%{"type" => "relative", "minute_offset" => offset}, _tz)
       when is_integer(offset),
       do: {:ok, %{kind: :relative, offset_minutes: offset}}

  defp reminder_attrs(%{"type" => "absolute", "due" => %{} = due}, timezone) do
    case parse_due(due, timezone) do
      {%Date{} = day, %Time{} = time} ->
        local = NaiveDateTime.new!(day, time)

        at =
          case DateTime.from_naive(local, timezone) do
            {:ok, dt} -> dt
            {:ambiguous, first, _} -> first
            {:gap, _, just_after} -> just_after
          end

        {:ok, %{kind: :absolute, at: DateTime.shift_zone!(at, "Etc/UTC")}}

      _date_only ->
        :error
    end
  end

  defp reminder_attrs(_reminder, _timezone), do: :error

  defp body(task, by_id) do
    description = blank_to_nil(task["description"])

    case Map.get(by_id, task["parent_id"]) do
      nil ->
        description

      parent ->
        Enum.join(
          Enum.reject(["Subtask of: #{parent["content"]}", description], &is_nil/1),
          "\n\n"
        )
    end
  end

  @doc "Todoist API priority (4 = P1 ... 1 = P4) to ours (1 = P1 ... 4 = P4)."
  def priority(api_priority) when api_priority in 1..4, do: 5 - api_priority
  def priority(_), do: 4

  @doc """
  Turns a Todoist `due` object into `{due_date, due_time}` local to
  `timezone`. Handles full-day dates ("2026-12-14"), floating times
  ("2026-12-14T10:00:00") and fixed UTC times ("2026-12-14T16:00:00Z").
  """
  def parse_due(nil, _timezone), do: {nil, nil}

  def parse_due(%{"date" => date}, timezone) when is_binary(date) do
    cond do
      byte_size(date) == 10 ->
        case Date.from_iso8601(date) do
          {:ok, date} -> {date, nil}
          _ -> {nil, nil}
        end

      String.ends_with?(date, "Z") or Regex.match?(~r/[+-]\d\d:\d\d$/, date) ->
        with {:ok, utc, _offset} <- DateTime.from_iso8601(date),
             {:ok, local} <- DateTime.shift_zone(utc, timezone) do
          {DateTime.to_date(local), local |> DateTime.to_time() |> Time.truncate(:second)}
        else
          _ -> {nil, nil}
        end

      true ->
        case NaiveDateTime.from_iso8601(date) do
          {:ok, naive} ->
            {NaiveDateTime.to_date(naive),
             naive |> NaiveDateTime.to_time() |> Time.truncate(:second)}

          _ ->
            {nil, nil}
        end
    end
  end

  def parse_due(_due, _timezone), do: {nil, nil}

  defp order(map, key) do
    case map[key] do
      n when is_integer(n) -> n
      _ -> 0
    end
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(text) do
    if String.trim(text) == "", do: nil, else: text
  end
end
