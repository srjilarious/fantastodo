defmodule FantastodoWeb.Api.ItemController do
  use FantastodoWeb, :controller

  alias Fantastodo.{Ai, DateText, QuickAdd, Reminders, Todos}
  alias Fantastodo.Accounts.User
  alias FantastodoWeb.Api.{ApiJSON, FallbackController}

  action_fallback FantastodoWeb.Api.FallbackController

  @item_fields ~w(title body priority due_date due_time quantity recurrence)

  @doc "An item with its reminders and history."
  def show(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope
    item = Todos.get_item!(scope, id)

    json(conn, %{
      item: ApiJSON.item(item),
      reminders: Enum.map(Reminders.list_reminders(scope, item), &ApiJSON.reminder/1),
      events: Enum.map(Todos.item_events(scope, item), &ApiJSON.event/1)
    })
  end

  @doc """
  Adds an item to a list from fields. In shopping lists an item with the
  same name is reused (its quantity grows, or a past item comes back).
  """
  def create(conn, %{"list_id" => list_id} = params) do
    scope = conn.assigns.current_scope
    list = Todos.get_list!(scope, list_id)
    attrs = Map.take(params, @item_fields)

    result =
      if list.kind == :shopping,
        do: Todos.add_shopping_item(scope, list, attrs, params["section_id"]),
        else: Todos.create_item(scope, list, attrs, params["section_id"])

    with {:ok, item} <- result do
      conn |> put_status(:created) |> json(%{item: ApiJSON.item(item)})
    end
  end

  @doc """
  Adds an item from a quick-add line ("Pay rent every 1st p1 #home").
  Without a `#list` tag it goes to `list_id`, or the Inbox.
  `default_due_date` applies when the text names no date (the Today view).
  """
  def quick_add(conn, %{"text" => text} = params) when is_binary(text) do
    scope = conn.assigns.current_scope

    cond do
      String.trim(text) == "" ->
        FallbackController.error(conn, :unprocessable_entity, "invalid", "text is empty")

      params["sort"] in [true, "true"] ->
        list = params["list_id"] && Todos.get_list!(scope, params["list_id"])

        with {:ok, item, sorting?} <-
               Ai.capture(scope, text, list: list, section_id: params["section_id"]) do
          conn |> put_status(:created) |> json(%{item: ApiJSON.item(item), sorting: sorting?})
        end

      true ->
        quick_add_plain(conn, scope, text, params)
    end
  end

  defp quick_add_plain(conn, scope, text, params) do
    list = params["list_id"] && Todos.get_list!(scope, params["list_id"])

    default_due =
      case Date.from_iso8601(params["default_due_date"] || "") do
        {:ok, date} -> date
        _ -> nil
      end

    options = [list: list, section_id: params["section_id"], default_due: default_due]

    with {:ok, item} <- QuickAdd.add(scope, text, options) do
      conn |> put_status(:created) |> json(%{item: ApiJSON.item(item), sorting: false})
    end
  end

  @doc """
  Queues an AI sort of the item (202). A 422 `ai_not_configured` means the
  user hasn't saved an API key.
  """
  def sort(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    case Ai.request_sort(scope, Todos.get_item!(scope, id)) do
      {:ok, item} ->
        conn |> put_status(:accepted) |> json(%{item: ApiJSON.item(item)})

      {:error, :not_configured} ->
        FallbackController.error(
          conn,
          :unprocessable_entity,
          "ai_not_configured",
          "Set up AI sorting in Settings first"
        )
    end
  end

  @doc """
  Updates item fields. `recurrence_text` ("every 2nd tue at 6pm") sets the
  repeat (and the time, if it names one) the way quick add reads it; an
  unreadable phrase is a 422 with code `unreadable_repeat`.
  """
  def update(conn, %{"id" => id} = params) do
    scope = conn.assigns.current_scope
    item = Todos.get_item!(scope, id)

    with {:ok, attrs} <- update_attrs(item, params, User.today(scope.user)),
         {:ok, item} <- Todos.update_item(scope, item, attrs) do
      json(conn, %{item: ApiJSON.item(item)})
    end
  end

  defp update_attrs(item, %{"recurrence_text" => text} = params, today) when is_binary(text) do
    case DateText.parse_recurrence(text, item.due_date || today) do
      {:ok, rule, time} ->
        attrs = params |> Map.take(@item_fields) |> Map.put("recurrence", rule)
        {:ok, if(time, do: Map.put(attrs, "due_time", time), else: attrs)}

      :error ->
        {:error, :unreadable_repeat}
    end
  end

  defp update_attrs(_item, params, _today), do: {:ok, Map.take(params, @item_fields)}

  def delete(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, _} <- Todos.delete_item(scope, Todos.get_item!(scope, id)) do
      send_resp(conn, :no_content, "")
    end
  end

  @doc """
  Sets the status (todo, in_progress, blocked, done), or with
  `"status": "next"` moves it one step along the user's bubble cycle.
  Finishing a repeating item moves it to its next date instead.
  """
  def status(conn, %{"id" => id, "status" => status}) do
    scope = conn.assigns.current_scope
    item = Todos.get_item!(scope, id)

    status =
      case status do
        "next" -> {:ok, Todos.next_status(scope, item, item.list)}
        s when s in ~w(todo in_progress blocked done) -> {:ok, String.to_existing_atom(s)}
        _ -> {:error, :invalid_status}
      end

    with {:ok, status} <- status,
         {:ok, item} <- Todos.set_status(scope, item, status) do
      json(conn, %{item: ApiJSON.item(item)})
    end
  end

  @doc "Moves to `list_id` (default: same list) and `section_id`, before `before_id`."
  def move(conn, %{"id" => id} = params) do
    scope = conn.assigns.current_scope
    item = Todos.get_item!(scope, id)
    list_id = params["list_id"] || item.list_id

    with {:ok, item} <-
           Todos.move_item(scope, item, list_id, params["section_id"], params["before_id"]) do
      json(conn, %{item: ApiJSON.item(item)})
    end
  end

  def assign(conn, %{"id" => id} = params) do
    scope = conn.assigns.current_scope

    with {:ok, item} <-
           Todos.assign_item(scope, Todos.get_item!(scope, id), params["assignee_id"]) do
      json(conn, %{item: ApiJSON.item(item)})
    end
  end

  @doc "Puts a past shopping item back on its list with `quantity` (default 1)."
  def add_back(conn, %{"id" => id} = params) do
    scope = conn.assigns.current_scope
    quantity = params["quantity"] |> to_quantity()

    with {:ok, item} <- Todos.add_back(scope, Todos.get_item!(scope, id), quantity) do
      json(conn, %{item: ApiJSON.item(item)})
    end
  end

  defp to_quantity(n) when is_integer(n), do: n |> max(1) |> min(999)

  defp to_quantity(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, ""} -> to_quantity(n)
      _ -> 1
    end
  end

  defp to_quantity(_), do: 1
end
