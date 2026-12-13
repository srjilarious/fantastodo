defmodule Fantastodo.Todos do
  @moduledoc """
  Lists, sections and items.

  Every function takes the current `Fantastodo.Accounts.Scope` first and only
  touches data that scope may access. The web UI and the future JSON API both
  go through here, so access rules live in one place (`lists_query/1`).

  Changes are broadcast on PubSub so every open view stays in sync:

    * `"list:<id>"` gets `{:list_changed, list_id}` when a list's sections or
      items change.
    * `"lists:<user_id>"` gets `:lists_changed` when the user's list tree
      (names, nesting, order, open counts) changes.
  """
  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias Fantastodo.Accounts.Scope
  alias Fantastodo.Repo
  alias Fantastodo.Todos.{Item, ItemEvent, List, Section}

  ## PubSub

  def subscribe_list(list_id), do: Phoenix.PubSub.subscribe(Fantastodo.PubSub, "list:#{list_id}")

  def subscribe_lists(%Scope{user: user}),
    do: Phoenix.PubSub.subscribe(Fantastodo.PubSub, "lists:#{user.id}")

  defp broadcast_list(%List{id: id, user_id: user_id}) do
    Phoenix.PubSub.broadcast(Fantastodo.PubSub, "list:#{id}", {:list_changed, id})
    # Open counts in the sidebar change with most item changes.
    broadcast_lists(user_id)
  end

  defp broadcast_lists(user_id) do
    Phoenix.PubSub.broadcast(Fantastodo.PubSub, "lists:#{user_id}", :lists_changed)
  end

  ## Lists

  # Lists the scope may see. M3 widens this to lists shared with the user.
  defp lists_query(%Scope{user: user}) do
    from l in List, where: l.user_id == ^user.id and is_nil(l.archived_at)
  end

  defp accessible_list_ids(scope), do: from(l in lists_query(scope), select: l.id)

  @doc "Gets a list the scope can access. Raises `Ecto.NoResultsError` otherwise."
  def get_list!(%Scope{} = scope, id) do
    Repo.one!(from l in lists_query(scope), where: l.id == ^id)
  end

  @doc "Returns the user's Inbox list, creating it the first time."
  def get_or_create_inbox(%Scope{user: user} = scope) do
    case Repo.one(from l in lists_query(scope), where: l.inbox) do
      %List{} = list ->
        list

      nil ->
        %List{user_id: user.id, name: "Inbox", inbox: true, position: 0}
        |> Repo.insert!(
          on_conflict: :nothing,
          conflict_target: {:unsafe_fragment, "(user_id) WHERE inbox"}
        )

        Repo.one!(from l in lists_query(scope), where: l.inbox)
    end
  end

  @doc """
  Returns the list tree as nested maps, ordered by position:
  `[%{list: %List{}, children: [...]}]`. The Inbox comes first.
  """
  def list_tree(%Scope{} = scope) do
    lists =
      Repo.all(
        from l in lists_query(scope), order_by: [desc: l.inbox, asc: l.position, asc: l.name]
      )

    by_parent = Enum.group_by(lists, & &1.parent_id)
    build_tree(by_parent, nil)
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
    if parent_id, do: get_list!(scope, parent_id)

    position = next_position(from(l in List, where: l.user_id == ^user.id), :parent_id, parent_id)

    %List{user_id: user.id, parent_id: parent_id, position: position}
    |> List.changeset(attrs)
    |> Repo.insert()
    |> tap_ok(fn _ -> broadcast_lists(user.id) end)
  end

  def update_list(%Scope{} = scope, %List{} = list, attrs) do
    list = get_list!(scope, list.id)

    list
    |> List.changeset(attrs)
    |> Repo.update()
    |> tap_ok(fn list ->
      broadcast_list(list)
    end)
  end

  @doc "Deletes a list with its sub-lists, sections and items. The Inbox can't be deleted."
  def delete_list(%Scope{} = scope, %List{} = list) do
    list = get_list!(scope, list.id)

    if list.inbox do
      {:error, :inbox}
    else
      Repo.delete(list)
      |> tap_ok(fn _ -> broadcast_list(list) end)
    end
  end

  def toggle_list_collapsed(%Scope{} = scope, list_id) do
    list = get_list!(scope, list_id)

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
    list = get_list!(scope, list.id)
    if parent_id, do: get_list!(scope, parent_id)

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
    list = get_list!(scope, list.id)
    position = next_position(from(s in Section), :list_id, list.id)

    %Section{list_id: list.id, position: position}
    |> Section.changeset(attrs)
    |> Repo.insert()
    |> tap_ok(fn _ -> broadcast_list(list) end)
  end

  def update_section(%Scope{} = scope, %Section{} = section, attrs) do
    section = get_section!(scope, section.id)

    section
    |> Section.changeset(attrs)
    |> Repo.update()
    |> tap_ok(fn _ -> broadcast_list(section.list) end)
  end

  @doc "Deletes a section and the items in it."
  def delete_section(%Scope{} = scope, %Section{} = section) do
    section = get_section!(scope, section.id)

    Repo.delete(section)
    |> tap_ok(fn _ -> broadcast_list(section.list) end)
  end

  def toggle_section_collapsed(%Scope{} = scope, section_id) do
    section = get_section!(scope, section_id)

    section
    |> Ecto.Changeset.change(collapsed: !section.collapsed)
    |> Repo.update()
    |> tap_ok(fn _ -> broadcast_list(section.list) end)
  end

  @doc "Moves a section just before `before_id` (nil for last)."
  def move_section(%Scope{} = scope, %Section{} = section, before_id) do
    section = get_section!(scope, section.id)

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
    list = get_list!(scope, list.id)
    if section_id, do: ensure_section_in_list!(scope, section_id, list.id)

    position =
      next_position(from(i in Item, where: i.list_id == ^list.id), :section_id, section_id)

    changeset =
      %Item{list_id: list.id, section_id: section_id, position: position, created_by_id: user.id}
      |> Item.changeset(attrs)

    Multi.new()
    |> Multi.insert(:item, changeset)
    |> Multi.insert(:event, fn %{item: item} -> event(item, user, :created, %{}) end)
    |> Repo.transaction()
    |> case do
      {:ok, %{item: item}} ->
        broadcast_list(list)
        {:ok, item}

      {:error, :item, changeset, _} ->
        {:error, changeset}
    end
  end

  @doc "Updates title, body, priority and due date/time."
  def update_item(%Scope{user: user} = scope, %Item{} = item, attrs) do
    item = get_item!(scope, item.id)
    changeset = Item.changeset(item, attrs)

    if changeset.changes == %{} do
      {:ok, item}
    else
      fields = changeset.changes |> Map.keys() |> Enum.map(&to_string/1) |> Enum.sort()

      Multi.new()
      |> Multi.update(:item, changeset)
      |> Multi.insert(:event, fn %{item: item} ->
        event(item, user, :edited, %{"fields" => fields})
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

  def set_status(%Scope{user: user} = scope, %Item{} = item, status) when is_atom(status) do
    item = get_item!(scope, item.id)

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

  @doc """
  Moves an item to `section_id` (nil for no section) of `list_id`, just
  before the item `before_id` (nil for last in that group).
  """
  def move_item(%Scope{user: user} = scope, %Item{} = item, list_id, section_id, before_id \\ nil) do
    item = get_item!(scope, item.id)
    target = get_list!(scope, list_id)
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

  def delete_item(%Scope{} = scope, %Item{} = item) do
    item = get_item!(scope, item.id)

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
    list = get_list!(scope, list.id)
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
    list = get_list!(scope, list.id)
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
