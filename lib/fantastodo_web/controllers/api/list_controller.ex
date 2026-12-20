defmodule FantastodoWeb.Api.ListController do
  use FantastodoWeb, :controller

  alias Fantastodo.{Sharing, Todos}
  alias FantastodoWeb.Api.ApiJSON

  action_fallback FantastodoWeb.Api.FallbackController

  @doc "Your list tree and the lists shared with you, with open counts."
  def index(conn, _params) do
    scope = conn.assigns.current_scope
    Todos.get_or_create_inbox(scope)
    counts = Todos.open_counts(scope)
    role = &Todos.role(scope, &1)

    json(conn, %{
      lists: Enum.map(Todos.list_tree(scope), &ApiJSON.tree_node(&1, counts, role)),
      shared: Enum.map(Todos.shared_tree(scope), &ApiJSON.tree_node(&1, counts, role))
    })
  end

  @doc """
  One list with its sections, items and members. Done items are included
  (shopping lists need them for past items); clients filter as they like.
  """
  def show(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope
    list = Todos.get_list!(scope, id)
    %{sections: sections, items: items} = Todos.list_contents(scope, list)

    json(conn, %{
      list: ApiJSON.list(list, Todos.role(scope, list)),
      sections: Enum.map(sections, &ApiJSON.section/1),
      items: items |> Map.values() |> List.flatten() |> Enum.map(&ApiJSON.item/1),
      members: Enum.map(Todos.list_members(scope, list), &ApiJSON.member/1)
    })
  end

  def create(conn, params) do
    scope = conn.assigns.current_scope

    with {:ok, list} <-
           Todos.create_list(scope, Map.take(params, ~w(name kind color)), params["parent_id"]) do
      conn |> put_status(:created) |> json(%{list: ApiJSON.list(list, :owner)})
    end
  end

  def update(conn, %{"id" => id} = params) do
    scope = conn.assigns.current_scope
    list = Todos.get_list!(scope, id)

    with {:ok, list} <- Todos.update_list(scope, list, Map.take(params, ~w(name kind color))) do
      json(conn, %{list: ApiJSON.list(list, Todos.role(scope, list))})
    end
  end

  def delete(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, _} <- Todos.delete_list(scope, Todos.get_list!(scope, id)) do
      send_resp(conn, :no_content, "")
    end
  end

  @doc "Moves a list under `parent_id` (nil for top level), before `before_id`."
  def move(conn, %{"id" => id} = params) do
    scope = conn.assigns.current_scope

    with {:ok, list} <-
           Todos.move_list(
             scope,
             Todos.get_list!(scope, id),
             params["parent_id"],
             params["before_id"]
           ) do
      json(conn, %{list: ApiJSON.list(list, :owner)})
    end
  end

  @doc "Sets every done item back to todo (checklists)."
  def reset(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope
    {:ok, count} = Todos.reset_list(scope, Todos.get_list!(scope, id))
    json(conn, %{reset: count})
  end

  def leave(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with :ok <- Sharing.leave_list(scope, Todos.get_list!(scope, id)) do
      send_resp(conn, :no_content, "")
    end
  end
end
