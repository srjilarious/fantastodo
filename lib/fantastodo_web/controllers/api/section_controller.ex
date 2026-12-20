defmodule FantastodoWeb.Api.SectionController do
  use FantastodoWeb, :controller

  alias Fantastodo.Todos
  alias FantastodoWeb.Api.ApiJSON

  action_fallback FantastodoWeb.Api.FallbackController

  def create(conn, %{"list_id" => list_id} = params) do
    scope = conn.assigns.current_scope
    list = Todos.get_list!(scope, list_id)

    with {:ok, section} <- Todos.create_section(scope, list, Map.take(params, ["name"])) do
      conn |> put_status(:created) |> json(%{section: ApiJSON.section(section)})
    end
  end

  def update(conn, %{"id" => id} = params) do
    scope = conn.assigns.current_scope

    with {:ok, section} <-
           Todos.update_section(scope, Todos.get_section!(scope, id), Map.take(params, ["name"])) do
      json(conn, %{section: ApiJSON.section(section)})
    end
  end

  def delete(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, _} <- Todos.delete_section(scope, Todos.get_section!(scope, id)) do
      send_resp(conn, :no_content, "")
    end
  end

  def move(conn, %{"id" => id} = params) do
    scope = conn.assigns.current_scope
    Todos.move_section(scope, Todos.get_section!(scope, id), params["before_id"])
    send_resp(conn, :no_content, "")
  end
end
