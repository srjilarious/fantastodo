defmodule FantastodoWeb.Api.MeController do
  use FantastodoWeb, :controller

  alias Fantastodo.Accounts
  alias FantastodoWeb.Api.ApiJSON

  action_fallback FantastodoWeb.Api.FallbackController

  def show(conn, _params), do: json(conn, %{user: ApiJSON.user(conn.assigns.current_scope.user)})

  @doc """
  Updates display_name, timezone, status_cycle, auto_reminder_minutes,
  light_theme and dark_theme.
  """
  def update(conn, params) do
    attrs =
      Map.take(
        params,
        ~w(display_name timezone status_cycle auto_reminder_minutes light_theme dark_theme)
      )

    with {:ok, user} <- Accounts.update_user_preferences(conn.assigns.current_scope.user, attrs) do
      json(conn, %{user: ApiJSON.user(user)})
    end
  end
end
