defmodule FantastodoWeb.Api.AgendaController do
  use FantastodoWeb, :controller

  alias Fantastodo.Accounts.User
  alias Fantastodo.Todos
  alias FantastodoWeb.Api.ApiJSON

  @doc "Overdue and today's items (`/api/today`)."
  def today(conn, _params) do
    scope = conn.assigns.current_scope
    today = User.today(scope.user)
    items(conn, Todos.due_items(scope, nil, today), today)
  end

  @doc "Everything due in the next `days` (default 14, at most 90), overdue included."
  def upcoming(conn, params) do
    scope = conn.assigns.current_scope
    today = User.today(scope.user)
    days = params |> Map.get("days", "14") |> to_string() |> Integer.parse() |> elem_or(14)
    items(conn, Todos.due_items(scope, nil, Date.add(today, min(max(days, 1), 90))), today)
  end

  def search(conn, %{"q" => q}) when is_binary(q) and q != "" do
    scope = conn.assigns.current_scope
    items(conn, Todos.search_items(scope, q), User.today(scope.user))
  end

  def search(conn, _params), do: json(conn, %{items: []})

  def assigned(conn, _params) do
    scope = conn.assigns.current_scope
    items(conn, Todos.assigned_items(scope), User.today(scope.user))
  end

  defp items(conn, items, today) do
    json(conn, %{today: today, items: Enum.map(items, &ApiJSON.item/1)})
  end

  defp elem_or({n, _}, _default), do: n
  defp elem_or(:error, default), do: default
end
