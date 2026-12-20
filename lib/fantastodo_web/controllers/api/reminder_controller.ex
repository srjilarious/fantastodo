defmodule FantastodoWeb.Api.ReminderController do
  use FantastodoWeb, :controller

  alias Fantastodo.{Reminders, Todos}
  alias FantastodoWeb.Api.ApiJSON

  action_fallback FantastodoWeb.Api.FallbackController

  @doc """
  Adds a reminder to an item: `{"offset_minutes": 30}` (before the due
  time) or `{"at": "2026-12-20T15:00:00Z"}`.
  """
  def create(conn, %{"item_id" => item_id} = params) do
    scope = conn.assigns.current_scope
    item = Todos.get_item!(scope, item_id)

    attrs =
      if params["at"],
        do: %{"kind" => "absolute", "at" => params["at"]},
        else: %{"kind" => "relative", "offset_minutes" => params["offset_minutes"]}

    with {:ok, reminder} <- Reminders.create_reminder(scope, item, attrs) do
      conn |> put_status(:created) |> json(%{reminder: ApiJSON.reminder(reminder)})
    end
  end

  def delete(conn, %{"id" => id}) do
    with {:ok, _} <- Reminders.delete_reminder(conn.assigns.current_scope, id) do
      send_resp(conn, :no_content, "")
    end
  end
end
