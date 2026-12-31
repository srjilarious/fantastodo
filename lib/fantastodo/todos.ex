defmodule Fantastodo.Todos do
  @moduledoc """
  Lists, sections and items.

  Every function takes the current `Fantastodo.Accounts.Scope` first and only
  touches data that scope may access. The web UI and the JSON API both go
  through here, so access rules live in one place: `lists_query/1` for
  reading, `role/2` for writing.

  Access: a user sees their own lists plus lists shared with them
  (`Fantastodo.Sharing.ListShare`) and everything under those. Owners and
  `:edit` members change items and sections; only the owner changes the
  list itself (name, kind, nesting, sharing). A write without the right
  role raises `Fantastodo.Todos.ForbiddenError` (HTTP 403); the UI hides
  those controls, so it only happens to hand-made requests.

  Changes are broadcast on PubSub so every open view stays in sync:

    * `"list:<id>"` gets `{:list_changed, list_id}` when a list's sections or
      items change.
    * `"lists:<user_id>"` gets `:lists_changed` when the user's list tree
      (names, nesting, order, open counts) changes. Members of a shared list
      get it too.
  """
  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias Fantastodo.Accounts.{Scope, User}
  alias Fantastodo.{Recurrence, Reminders, Repo}
  alias Fantastodo.Sharing.ListShare
  alias Fantastodo.Todos.{ForbiddenError, Item, ItemEvent, List, Section}

  ## PubSub

  def subscribe_list(list_id), do: Phoenix.PubSub.subscribe(Fantastodo.PubSub, "list:#{list_id}")

  def subscribe_lists(%Scope{user: user}),
    do: Phoenix.PubSub.subscribe(Fantastodo.PubSub, "lists:#{user.id}")

  defp broadcast_list(%List{id: id} = list) do
    Phoenix.PubSub.broadcast(Fantastodo.PubSub, "list:#{id}", {:list_changed, id})
    # Open counts in the sidebar change with most item changes.
    Enum.each(member_ids(list), &broadcast_lists/1)
  end

  defp broadcast_lists(user_id) do
    Phoenix.PubSub.broadcast(Fantastodo.PubSub, "lists:#{user_id}", :lists_changed)
  end

  # The owner plus everyone with a share on the list or a list above it.
  defp member_ids(%List{} = list) do
    ancestors = ancestor_ids(list)

    shared =
      Repo.all(from s in ListShare, where: s.list_id in ^ancestors, select: s.user_id)

    Enum.uniq([list.user_id | shared])
  end

  # The list's id and the ids of every list above it.
  defp ancestor_ids(%List{} = list) do
    parents =
      Repo.all(from l in List, where: l.user_id == ^list.user_id, select: {l.id, l.parent_id})
      |> Map.new()

    Stream.iterate(list.id, &Map.get(parents, &1))
    |> Enum.take_while(&(&1 != nil))
    |> Enum.take(100)
  end

  ## Access

  @doc """
  Lists shared with the scope's user, with their sub-lists:
  `%{list_id => :view | :edit}`. Overlapping shares give the stronger role.
  """
  def shared_access(%Scope{user: user}) do
    shares =
      Repo.all(from s in ListShare, where: s.user_id == ^user.id, select: {s.list_id, s.role})

    if shares == [] do
      %{}
    else
      root_ids = Enum.map(shares, &elem(&1, 0))

      owner_ids =
        Repo.all(from l in List, where: l.id in ^root_ids, distinct: true, select: l.user_id)

      by_parent =
        Repo.all(
          from l in List,
            where: l.user_id in ^owner_ids and is_nil(l.archived_at),
            select: {l.parent_id, l.id}
        )
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

      for {root_id, role} <- shares,
          list_id <- [root_id | collect_descendants(by_parent, root_id)],
          reduce: %{} do
        acc -> Map.update(acc, list_id, role, &stronger_role(&1, role))
      end
    end
  end

  defp stronger_role(:edit, _), do: :edit
  defp stronger_role(_, role), do: role

  @doc "The scope's role on a list: `:owner`, `:edit`, `:view`, or nil."
  def role(%Scope{user: user} = scope, %List{} = list) do
    if list.user_id == user.id, do: :owner, else: Map.get(shared_access(scope), list.id)
  end

  @doc "Whether the scope may change the list's items and sections."
  def can_edit?(scope, list), do: role(scope, list) in [:owner, :edit]

  defp authorize_edit!(scope, list) do
    if not can_edit?(scope, list), do: raise(ForbiddenError, "You can only view this list.")
    list
  end

  defp authorize_owner!(scope, list) do
    if role(scope, list) != :owner,
      do: raise(ForbiddenError, "Only the list's owner can do that.")

    list
  end

  ## Lists

  # Lists the scope may see: their own, plus shared ones.
  defp lists_query(%Scope{user: user} = scope) do
    shared_ids = scope |> shared_access() |> Map.keys()

    from l in List,
      where: (l.user_id == ^user.id or l.id in ^shared_ids) and is_nil(l.archived_at)
  end

  defp accessible_list_ids(scope), do: from(l in lists_query(scope), select: l.id)

  @doc "Gets a list the scope can access. Raises `Ecto.NoResultsError` otherwise."
  def get_list!(%Scope{} = scope, id) do
    Repo.one!(from l in lists_query(scope), where: l.id == ^id)
  end

  @doc "Returns the user's Inbox list, creating it the first time."
  def get_or_create_inbox(%Scope{user: user} = scope) do
    case Repo.one(from l in lists_query(scope), where: l.inbox and l.user_id == ^user.id) do
      %List{} = list ->
        list

      nil ->
        %List{user_id: user.id, name: "Inbox", inbox: true, position: 0}
        |> Repo.insert!(
          on_conflict: :nothing,
          conflict_target: {:unsafe_fragment, "(user_id) WHERE inbox"}
        )

        Repo.one!(from l in lists_query(scope), where: l.inbox and l.user_id == ^user.id)
    end
  end

  @doc """
  Returns the user's own list tree as nested maps, ordered by position:
  `[%{list: %List{}, children: [...]}]`. The Inbox comes first.
  """
  def list_tree(%Scope{user: user} = scope) do
    lists =
      Repo.all(
        from l in lists_query(scope),
          where: l.user_id == ^user.id,
          order_by: [desc: l.inbox, asc: l.position, asc: l.name]
      )

    by_parent = Enum.group_by(lists, & &1.parent_id)
    build_tree(by_parent, nil)
  end

  @doc """
  Lists shared with the user, as trees like `list_tree/1`. The roots are
  the shared lists themselves, by name.
  """
  def shared_tree(%Scope{user: user} = scope) do
    lists =
      Repo.all(
        from l in lists_query(scope),
          where: l.user_id != ^user.id,
          order_by: [asc: l.position, asc: l.name]
      )

    ids = MapSet.new(lists, & &1.id)
    {roots, children} = Enum.split_with(lists, &(not MapSet.member?(ids, &1.parent_id)))
    by_parent = Enum.group_by(children, & &1.parent_id)

    roots
    |> Enum.sort_by(&String.downcase(&1.name))
    |> Enum.map(fn list -> %{list: list, children: build_tree(by_parent, list.id)} end)
  end

  defp build_tree(by_parent, parent_id) do
    by_parent
    |> Map.get(parent_id, [])
    |> Enum.map(fn list -> %{list: list, children: build_tree(by_parent, list.id)} end)
  end

  @doc "Returns `%{list_id => number of items not done}` for the scope's lists."
  def open_counts(%Scope{} = scope) do
    Repo.all(
      from i in Item,
        where: i.list_id in subquery(accessible_list_ids(scope)),
        where: i.status != :done,
        group_by: i.list_id,
        select: {i.list_id, count(i.id)}
    )
    |> Map.new()
  end

  def change_list(%List{} = list, attrs \\ %{}), do: List.changeset(list, attrs)

  @doc "Creates a list at the end of its siblings. `parent_id` may be nil."
  def create_list(%Scope{user: user} = scope, attrs, parent_id \\ nil) do
    if parent_id, do: authorize_owner!(scope, get_list!(scope, parent_id))

    position = next_position(from(l in List, where: l.user_id == ^user.id), :parent_id, parent_id)

    %List{user_id: user.id, parent_id: parent_id, position: position}
    |> List.changeset(attrs)
    |> Repo.insert()
    |> tap_ok(fn _ -> broadcast_lists(user.id) end)
  end

  def update_list(%Scope{} = scope, %List{} = list, attrs) do
    list = authorize_owner!(scope, get_list!(scope, list.id))

    list
    |> List.changeset(attrs)
    |> Repo.update()
    |> tap_ok(fn list ->
      broadcast_list(list)
    end)
  end

  @doc "Deletes a list with its sub-lists, sections and items. The Inbox can't be deleted."
  def delete_list(%Scope{} = scope, %List{} = list) do
    list = authorize_owner!(scope, get_list!(scope, list.id))

    if list.inbox do
      {:error, :inbox}
    else
      Repo.delete(list)
      |> tap_ok(fn _ -> broadcast_list(list) end)
    end
  end

  def toggle_list_collapsed(%Scope{} = scope, list_id) do
    list = authorize_owner!(scope, get_list!(scope, list_id))

    list
    |> Ecto.Changeset.change(collapsed: !list.collapsed)
    |> Repo.update()
    |> tap_ok(fn _ -> broadcast_lists(list.user_id) end)
  end

  @doc """
  Moves a list under `parent_id` (nil for top level), just before the
  sibling `before_id` (nil for last). A list can't move under itself or its own
  descendants, and the Inbox stays at the top level.
  """
  def move_list(%Scope{} = scope, %List{} = list, parent_id, before_id \\ nil) do
    list = authorize_owner!(scope, get_list!(scope, list.id))
    if parent_id, do: authorize_owner!(scope, get_list!(scope, parent_id))

    cond do
      list.inbox and parent_id != nil ->
        {:error, :inbox}

      parent_id != nil and parent_id in [list.id | descendant_ids(scope, list.id)] ->
        {:error, :cycle}

      true ->
        siblings =
          from(l in lists_query(scope),
            where: l.id != ^list.id and not l.inbox,
            order_by: [asc: l.position, asc: l.name],
            select: l.id
          )
          |> where_parent(:parent_id, parent_id)
          |> Repo.all()

        Repo.transaction(fn ->
          Repo.update_all(from(l in List, where: l.id == ^list.id), set: [parent_id: parent_id])
          renumber(List, insert_before(siblings, list.id, before_id))
        end)

        broadcast_lists(list.user_id)
        {:ok, get_list!(scope, list.id)}
    end
  end

  @doc "Ids of all lists under `list_id`, at any depth."
  def descendant_ids(%Scope{} = scope, list_id) do
    by_parent =
      Repo.all(from l in lists_query(scope), select: {l.parent_id, l.id})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    collect_descendants(by_parent, list_id)
  end

  defp collect_descendants(by_parent, id) do
    children = Map.get(by_parent, id, [])
    children ++ Enum.flat_map(children, &collect_descendants(by_parent, &1))
  end

  ## Sections

  def change_section(%Section{} = section, attrs \\ %{}), do: Section.changeset(section, attrs)

  def get_section!(%Scope{} = scope, id) do
    Repo.one!(
      from s in Section,
        join: l in List,
        on: l.id == s.list_id,
        where: l.id in subquery(accessible_list_ids(scope)),
        where: s.id == ^id,
        preload: [list: l]
    )
  end

  def create_section(%Scope{} = scope, %List{} = list, attrs) do
    list = authorize_edit!(scope, get_list!(scope, list.id))
    position = next_position(from(s in Section), :list_id, list.id)

    %Section{list_id: list.id, position: position}
    |> Section.changeset(attrs)
    |> Repo.insert()
    |> tap_ok(fn _ -> broadcast_list(list) end)
  end

  def update_section(%Scope{} = scope, %Section{} = section, attrs) do
    section = get_section!(scope, section.id)
    authorize_edit!(scope, section.list)

    section
    |> Section.changeset(attrs)
    |> Repo.update()
    |> tap_ok(fn _ -> broadcast_list(section.list) end)
  end

  @doc "Deletes a section and the items in it."
  def delete_section(%Scope{} = scope, %Section{} = section) do
    section = get_section!(scope, section.id)
    authorize_edit!(scope, section.list)

    Repo.delete(section)
    |> tap_ok(fn _ -> broadcast_list(section.list) end)
  end

  def toggle_section_collapsed(%Scope{} = scope, section_id) do
    section = get_section!(scope, section_id)
    authorize_edit!(scope, section.list)

    section
    |> Ecto.Changeset.change(collapsed: !section.collapsed)
    |> Repo.update()
    |> tap_ok(fn _ -> broadcast_list(section.list) end)
  end

  @doc "Moves a section just before `before_id` (nil for last)."
  def move_section(%Scope{} = scope, %Section{} = section, before_id) do
    section = get_section!(scope, section.id)
    authorize_edit!(scope, section.list)

    siblings =
      Repo.all(
        from s in Section,
          where: s.list_id == ^section.list_id and s.id != ^section.id,
          order_by: [asc: s.position],
          select: s.id
      )

    Repo.transaction(fn -> renumber(Section, insert_before(siblings, section.id, before_id)) end)
    broadcast_list(section.list)
    :ok
  end

  ## Items

  @doc """
  Returns a list's sections and items for display:
  `%{sections: [%Section{}], items: %{section_id_or_nil => [%Item{}]}}`.
  """
  def list_contents(%Scope{} = scope, %List{} = list) do
    list = get_list!(scope, list.id)

    sections =
      Repo.all(from s in Section, where: s.list_id == ^list.id, order_by: [asc: s.position])

    items =
      Repo.all(
        from i in Item,
          where: i.list_id == ^list.id,
          order_by: [asc: i.position, asc: i.inserted_at]
      )
      |> Enum.group_by(& &1.section_id)

    %{sections: sections, items: items}
  end

  def get_item!(%Scope{} = scope, id) do
    Repo.one!(
      from i in Item,
        join: l in List,
        on: l.id == i.list_id,
        where: l.id in subquery(accessible_list_ids(scope)),
        where: i.id == ^id,
        preload: [list: l, section: []]
    )
  end

  def change_item(%Item{} = item, attrs \\ %{}), do: Item.changeset(item, attrs)

  @doc """
  Creates an item at the end of a list (or of `section_id` within it).
  """
  def create_item(%Scope{user: user} = scope, %List{} = list, attrs, section_id \\ nil) do
    list = authorize_edit!(scope, get_list!(scope, list.id))
    if section_id, do: ensure_section_in_list!(scope, section_id, list.id)

    position =
      next_position(from(i in Item, where: i.list_id == ^list.id), :section_id, section_id)

    changeset =
      %Item{list_id: list.id, section_id: section_id, position: position, created_by_id: user.id}
      |> Item.changeset(attrs)
      |> default_due_for_recurrence(user)

    Multi.new()
    |> Multi.insert(:item, changeset)
    |> Multi.insert(:event, fn %{item: item} -> event(item, user, :created, %{}) end)
    |> Multi.run(:reminder, fn _repo, %{item: item} ->
      {:ok, Reminders.maybe_add_auto_reminder(user, item)}
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{item: item}} ->
        broadcast_list(list)
        {:ok, item}

      {:error, :item, changeset, _} ->
        {:error, changeset}
    end
  end

  @doc """
  Updates title, body, priority, quantity, due date/time and recurrence.
  Reminders follow a changed due date or time.
  """
  def update_item(%Scope{user: user} = scope, %Item{} = item, attrs) do
    item = get_item!(scope, item.id)
    authorize_edit!(scope, item.list)
    changeset = item |> Item.changeset(attrs) |> default_due_for_recurrence(user)

    if changeset.changes == %{} do
      {:ok, item}
    else
      fields = changeset.changes |> Map.keys() |> Enum.map(&to_string/1) |> Enum.sort()
      due_changed? = Enum.any?(["due_date", "due_time"], &(&1 in fields))

      Multi.new()
      |> Multi.update(:item, changeset)
      |> Multi.insert(:event, fn %{item: item} ->
        event(item, user, :edited, %{"fields" => fields})
      end)
      |> Multi.run(:reminders, fn _repo, %{item: updated} ->
        if due_changed? do
          if item.due_time == nil, do: Reminders.maybe_add_auto_reminder(user, updated)
          Reminders.reschedule_item(updated.id)
        end

        {:ok, nil}
      end)
      |> Repo.transaction()
      |> case do
        {:ok, %{item: updated}} ->
          broadcast_list(item.list)
          {:ok, updated}

        {:error, :item, changeset, _} ->
          {:error, changeset}
      end
    end
  end

  @doc """
  The status a click on the bubble moves to. Shopping and checklist items
  just toggle todo/done. Other items follow the user's `status_cycle`
  preference; done (and blocked) go back to todo.
  """
  def next_status(%Scope{user: user}, %Item{status: status}, %List{kind: kind}) do
    case {status, kind, user.status_cycle} do
      {:done, _, _} -> :todo
      {_, kind, _} when kind in [:shopping, :checklist] -> :done
      {:todo, _, :todo_progress_done} -> :in_progress
      {:todo, _, _} -> :done
      {:in_progress, _, _} -> :done
      {_, _, _} -> :todo
    end
  end

  @doc """
  Changes an item's status, with a history entry.

  Finishing a repeating item doesn't mark it done: its due date moves to the
  next occurrence, it goes back to todo, and a `:completed` event records
  the completion. Returns `{:ok, item}` either way; `item.due_date` tells
  where it went.
  """
  def set_status(%Scope{user: user} = scope, %Item{} = item, status) when is_atom(status) do
    item = get_item!(scope, item.id)
    authorize_edit!(scope, item.list)

    if status == :done and item.recurrence != nil,
      do: complete_recurring(scope, item, user),
      else: change_status(item, user, status)
  end

  defp change_status(item, user, status) do
    if item.status == status do
      {:ok, item}
    else
      data = %{"from" => to_string(item.status), "to" => to_string(status)}

      Multi.new()
      |> Multi.update(:item, Item.status_changeset(item, status))
      |> Multi.insert(:event, fn %{item: item} -> event(item, user, :status, data) end)
      |> Repo.transaction()
      |> case do
        {:ok, %{item: updated}} ->
          broadcast_list(item.list)
          {:ok, updated}

        {:error, _, reason, _} ->
          {:error, reason}
      end
    end
  end

  defp complete_recurring(scope, item, user) do
    next = Recurrence.next_date(item.recurrence, item.due_date, User.today(user))

    data = %{
      "due_date" => item.due_date && Date.to_iso8601(item.due_date),
      "next_due_date" => Date.to_iso8601(next)
    }

    changeset =
      item
      |> Item.status_changeset(:todo)
      |> Ecto.Changeset.change(due_date: next)

    Multi.new()
    |> Multi.update(:item, changeset)
    |> Multi.insert(:event, fn %{item: updated} -> event(updated, user, :completed, data) end)
    |> Multi.run(:reminders, fn _repo, %{item: updated} ->
      {:ok, Reminders.reschedule_item(updated.id)}
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{item: updated}} ->
        broadcast_list(item.list)
        {:ok, get_item!(scope, updated.id)}

      {:error, _, reason, _} ->
        {:error, reason}
    end
  end

  # A repeating item needs a date on its schedule. With no date, use the
  # rule's first one from today. When the rule changes (and the date
  # wasn't set in the same edit), move the date to the rule's first
  # occurrence on or after it, so "every 2nd tue" lands on a 2nd Tuesday.
  defp default_due_for_recurrence(changeset, user) do
    rule = Ecto.Changeset.get_field(changeset, :recurrence)
    due = Ecto.Changeset.get_field(changeset, :due_date)
    rule_changed? = Map.has_key?(changeset.changes, :recurrence)
    date_changed? = Map.has_key?(changeset.changes, :due_date)

    cond do
      rule == nil ->
        changeset

      due == nil ->
        today = User.today(user)
        first = Recurrence.first_on_or_after(rule, today, today)
        Ecto.Changeset.put_change(changeset, :due_date, first)

      rule_changed? and not date_changed? and rule["type"] != "after_completion" ->
        from = Enum.max([due, User.today(user)], Date)
        first = Recurrence.first_on_or_after(rule, from, from)
        Ecto.Changeset.put_change(changeset, :due_date, first)

      true ->
        changeset
    end
  end

  ## Members and assignment

  @doc """
  Everyone who can see a list: the owner first, then members by name, as
  `%{user: %User{}, role: :owner | :edit | :view}`. Shares on lists above
  this one count.
  """
  def list_members(%Scope{} = scope, %List{} = list) do
    list = get_list!(scope, list.id)
    ancestors = ancestor_ids(list)

    owner = Repo.get!(User, list.user_id)

    shared =
      Repo.all(
        from s in ListShare,
          join: u in assoc(s, :user),
          where: s.list_id in ^ancestors,
          select: {u, s.role}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.map(fn {user, roles} ->
        %{user: user, role: if(:edit in roles, do: :edit, else: :view)}
      end)
      |> Enum.reject(&(&1.user.id == owner.id))
      |> Enum.sort_by(&String.downcase(User.display_name(&1.user)))

    [%{user: owner, role: :owner} | shared]
  end

  @doc """
  Assigns an item to a member of its list (nil to unassign). The new
  assignee gets a push notification unless they assigned it themselves.
  """
  def assign_item(%Scope{user: user} = scope, %Item{} = item, assignee_id) do
    item = get_item!(scope, item.id)
    authorize_edit!(scope, item.list)

    assignee =
      if assignee_id do
        scope
        |> list_members(item.list)
        |> Enum.find(&(&1.user.id == assignee_id))
        |> case do
          nil -> raise ForbiddenError, "That person can't see this list."
          member -> member.user
        end
      end

    if item.assignee_id == assignee_id do
      {:ok, item}
    else
      data = %{
        "assignee" => assignee && User.display_name(assignee),
        "assignee_id" => assignee_id
      }

      Multi.new()
      |> Multi.update(:item, Ecto.Changeset.change(item, assignee_id: assignee_id))
      |> Multi.insert(:event, fn %{item: updated} -> event(updated, user, :assigned, data) end)
      |> Repo.transaction()
      |> case do
        {:ok, %{item: updated}} ->
          broadcast_list(item.list)

          if assignee && assignee.id != user.id do
            Fantastodo.Push.notify(assignee.id, %{
              "title" => "#{User.display_name(user)} assigned you a task",
              "body" => "#{item.title} · #{item.list.name}",
              "url" => "/lists/#{item.list_id}/items/#{item.id}",
              "tag" => "assigned:#{item.id}"
            })
          end

          {:ok, updated}

        {:error, _, reason, _} ->
          {:error, reason}
      end
    end
  end

  @doc "Open items assigned to the scope's user, soonest due first."
  def assigned_items(%Scope{user: user} = scope) do
    Repo.all(
      from i in Item,
        join: l in List,
        on: l.id == i.list_id,
        where: l.id in subquery(accessible_list_ids(scope)),
        where: i.assignee_id == ^user.id and i.status != :done,
        order_by: [asc_nulls_last: i.due_date, asc_nulls_last: i.due_time, asc: i.priority],
        preload: [list: l, section: []]
    )
  end

  ## Agenda and search

  @doc """
  Open items due on or before `to_date` (from `from_date` if given): the
  user's own unassigned items and anything assigned to them, from every list
  they can see, with list and section preloaded.
  Ordered by date, then time (untimed last), then priority.
  """
  def due_items(%Scope{} = scope, from_date, %Date{} = to_date) do
    query =
      from i in Item,
        join: l in List,
        on: l.id == i.list_id,
        where: l.id in subquery(accessible_list_ids(scope)),
        where: i.status != :done and not is_nil(i.due_date) and i.due_date <= ^to_date,
        # Your own unassigned items, plus anything assigned to you.
        where:
          i.assignee_id == ^scope.user.id or
            (is_nil(i.assignee_id) and l.user_id == ^scope.user.id),
        order_by: [
          asc: i.due_date,
          asc_nulls_last: i.due_time,
          asc: i.priority,
          asc: i.position
        ],
        preload: [list: l, section: []]

    query = if from_date, do: where(query, [i], i.due_date >= ^from_date), else: query
    Repo.all(query)
  end

  @doc """
  Items whose title or notes contain `text` (case-insensitive), open items
  first. At most 100.
  """
  def search_items(%Scope{} = scope, text) do
    pattern = "%" <> escape_like(String.trim(text)) <> "%"

    Repo.all(
      from i in Item,
        join: l in List,
        on: l.id == i.list_id,
        where: l.id in subquery(accessible_list_ids(scope)),
        where: ilike(i.title, ^pattern) or ilike(i.body, ^pattern),
        order_by: [asc: i.status == :done, desc: i.updated_at],
        limit: 100,
        preload: [list: l, section: []]
    )
  end

  defp escape_like(text) do
    String.replace(text, ~r/([\\%_])/, "\\\\\\1")
  end

  @doc """
  Finds a list by a quick-add tag such as `#groceries` or `#home-chores`:
  letters and digits are compared without case, spaces or punctuation.
  An exact match wins, then a unique prefix.
  """
  def find_list_by_tag(%Scope{} = scope, tag) do
    wanted = normalize_tag(tag)
    lists = Repo.all(from l in lists_query(scope), order_by: [asc: l.position])

    case Enum.filter(lists, &(normalize_tag(&1.name) == wanted)) do
      [list | _] ->
        list

      [] ->
        case Enum.filter(lists, &String.starts_with?(normalize_tag(&1.name), wanted)) do
          [list] when wanted != "" -> list
          _ -> nil
        end
    end
  end

  @doc "Like `find_list_by_tag/2`, for a section of `list`."
  def find_section_by_tag(%Scope{} = scope, %List{} = list, tag) do
    list = get_list!(scope, list.id)
    wanted = normalize_tag(tag)
    sections = Repo.all(from s in Section, where: s.list_id == ^list.id, order_by: s.position)

    Enum.find(sections, &(normalize_tag(&1.name) == wanted)) ||
      case Enum.filter(sections, &String.starts_with?(normalize_tag(&1.name), wanted)) do
        [section] when wanted != "" -> section
        _ -> nil
      end
  end

  defp normalize_tag(text),
    do: text |> String.downcase() |> String.replace(~r/[^\p{L}\p{N}]/u, "")

  @doc """
  Moves an item to `section_id` (nil for no section) of `list_id`, just
  before the item `before_id` (nil for last in that group).
  """
  def move_item(%Scope{user: user} = scope, %Item{} = item, list_id, section_id, before_id \\ nil) do
    item = get_item!(scope, item.id)
    authorize_edit!(scope, item.list)
    target = authorize_edit!(scope, get_list!(scope, list_id))
    if section_id, do: ensure_section_in_list!(scope, section_id, target.id)

    siblings =
      from(i in Item,
        where: i.list_id == ^target.id and i.id != ^item.id,
        order_by: [asc: i.position, asc: i.inserted_at],
        select: i.id
      )
      |> where_parent(:section_id, section_id)
      |> Repo.all()

    placement_changed? = item.list_id != target.id or item.section_id != section_id

    Repo.transaction(fn ->
      Repo.update_all(from(i in Item, where: i.id == ^item.id),
        set: [list_id: target.id, section_id: section_id, updated_at: DateTime.utc_now(:second)]
      )

      renumber(Item, insert_before(siblings, item.id, before_id))

      if placement_changed? do
        Repo.insert!(
          event(item, user, :moved, %{
            "from_list_id" => item.list_id,
            "to_list_id" => target.id,
            "from_section_id" => item.section_id,
            "to_section_id" => section_id
          })
        )
      end
    end)

    broadcast_list(target)
    if item.list_id != target.id, do: broadcast_list(item.list)
    {:ok, get_item!(scope, item.id)}
  end

  ## AI sorting

  @doc """
  The lists the scope can add items to (its own and those shared with edit
  rights, not archived), each with its sections in order:
  `[%{list: %List{}, sections: [%Section{}]}]`. The Inbox comes first.
  """
  def editable_places(%Scope{user: user} = scope) do
    access = shared_access(scope)

    lists =
      Repo.all(
        from l in lists_query(scope),
          order_by: [desc: l.inbox, asc: l.position, asc: l.name]
      )
      |> Enum.filter(&(&1.user_id == user.id or access[&1.id] == :edit))

    sections =
      Repo.all(
        from s in Section,
          where: s.list_id in ^Enum.map(lists, & &1.id),
          order_by: [asc: s.position, asc: s.inserted_at]
      )
      |> Enum.group_by(& &1.list_id)

    Enum.map(lists, &%{list: &1, sections: Map.get(sections, &1.id, [])})
  end

  @doc """
  Marks an item `:pending` (an AI sort was asked for), `:failed` (with a
  reason for the history) or nil. Writes an `:ai_sort` event for the first
  two.
  """
  def set_ai_sort(%Scope{user: user} = scope, %Item{} = item, state, reason \\ nil)
      when state in [:pending, :failed, nil] do
    item = get_item!(scope, item.id)
    authorize_edit!(scope, item.list)

    data =
      case state do
        :failed -> %{"state" => "failed", "reason" => reason}
        :pending -> %{"state" => "pending"}
        nil -> nil
      end

    Repo.transaction(fn ->
      Repo.update_all(from(i in Item, where: i.id == ^item.id), set: [ai_sort: state])
      if data, do: Repo.insert!(event(item, user, :ai_sort, data))
    end)

    broadcast_list(item.list)
    {:ok, %{item | ai_sort: state}}
  end

  def delete_item(%Scope{} = scope, %Item{} = item) do
    item = get_item!(scope, item.id)
    authorize_edit!(scope, item.list)

    Repo.delete(item)
    |> tap_ok(fn _ -> broadcast_list(item.list) end)
  end

  ## Shopping lists

  @doc """
  Adds an item to a shopping list, reusing an existing item with the same
  name (case-insensitive) rather than making a duplicate:

    * a past (done) item is added back with the given quantity
    * an item already on the list gets the quantity added to it
    * otherwise a new item is created

  Returns `{:ok, item}` or `{:error, changeset}`.
  """
  def add_shopping_item(%Scope{} = scope, %List{} = list, attrs, section_id \\ nil) do
    list = authorize_edit!(scope, get_list!(scope, list.id))
    title = attrs |> Map.get("title", "") |> String.trim()
    quantity = Map.get(attrs, "quantity", 1)

    existing =
      Repo.one(
        from i in Item,
          where:
            i.list_id == ^list.id and fragment("lower(?)", i.title) == ^String.downcase(title),
          order_by: [asc: i.status == :done, desc: i.times_added],
          limit: 1
      )

    case existing do
      nil -> create_item(scope, list, attrs, section_id)
      %Item{status: :done} = item -> add_back(scope, item, quantity)
      %Item{} = item -> update_item(scope, item, %{"quantity" => item.quantity + quantity})
    end
  end

  @doc """
  Puts a past shopping item back on the list: todo again, with `quantity`,
  and one more `times_added`.
  """
  def add_back(%Scope{user: user} = scope, %Item{} = item, quantity \\ 1) do
    item = get_item!(scope, item.id)
    authorize_edit!(scope, item.list)

    changeset =
      item
      |> Item.status_changeset(:todo)
      |> Ecto.Changeset.change(quantity: quantity, times_added: item.times_added + 1)

    Multi.new()
    |> Multi.update(:item, changeset)
    |> Multi.insert(:event, fn %{item: item} ->
      event(item, user, :readded, %{"quantity" => quantity})
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{item: updated}} ->
        broadcast_list(item.list)
        {:ok, updated}

      {:error, _, reason, _} ->
        {:error, reason}
    end
  end

  @doc """
  Orders past shopping items: most often added first, then most recently
  bought.
  """
  def sort_past_items(items) do
    Enum.sort_by(items, &{-&1.times_added, -completed_unix(&1)})
  end

  defp completed_unix(%Item{completed_at: nil}), do: 0
  defp completed_unix(%Item{completed_at: at}), do: DateTime.to_unix(at)

  @doc "Sets every done item in a list back to todo (for checklists)."
  def reset_list(%Scope{} = scope, %List{} = list) do
    list = authorize_edit!(scope, get_list!(scope, list.id))
    done = Repo.all(from i in Item, where: i.list_id == ^list.id and i.status == :done)

    Repo.transaction(fn ->
      Enum.each(done, fn item ->
        Repo.update!(Item.status_changeset(item, :todo))
        Repo.insert!(event(item, scope.user, :status, %{"from" => "done", "to" => "todo"}))
      end)
    end)

    broadcast_list(list)
    {:ok, length(done)}
  end

  @doc "An item's history, newest first, with the acting user preloaded."
  def item_events(%Scope{} = scope, %Item{} = item) do
    item = get_item!(scope, item.id)

    Repo.all(
      from e in ItemEvent,
        where: e.item_id == ^item.id,
        order_by: [desc: e.inserted_at],
        preload: [:user]
    )
  end

  ## Helpers

  defp event(item, user, kind, data) do
    %ItemEvent{item_id: item.id, user_id: user && user.id, kind: kind, data: data}
  end

  defp ensure_section_in_list!(scope, section_id, list_id) do
    section = get_section!(scope, section_id)
    if section.list_id != list_id, do: raise(Ecto.NoResultsError, queryable: Section)
    section
  end

  # Next free position among the rows of `query` whose `field` equals `value`.
  defp next_position(query, field, value) do
    max =
      query
      |> where_parent(field, value)
      |> select([r], max(r.position))
      |> Repo.one()

    (max || -1) + 1
  end

  defp where_parent(query, field, nil), do: where(query, [r], is_nil(field(r, ^field)))
  defp where_parent(query, field, value), do: where(query, [r], field(r, ^field) == ^value)

  defp insert_before(ids, id, before_id) do
    case Enum.find_index(ids, &(&1 == before_id)) do
      nil -> ids ++ [id]
      index -> Elixir.List.insert_at(ids, index, id)
    end
  end

  # Writes position = index for each id, in order.
  defp renumber(schema, ids) do
    ids
    |> Enum.with_index()
    |> Enum.each(fn {id, position} ->
      Repo.update_all(from(r in schema, where: r.id == ^id), set: [position: position])
    end)
  end

  defp tap_ok({:ok, value} = result, fun) do
    fun.(value)
    result
  end

  defp tap_ok(error, _fun), do: error
end
