defmodule FantastodoWeb.Api.DeviceController do
  @moduledoc """
  Phone push registration: `{"provider": "fcm" | "unified_push", "token":
  ..., "name": "Pixel 9"}`. For UnifiedPush the token is the endpoint URL.
  """
  use FantastodoWeb, :controller

  alias Fantastodo.Push
  alias FantastodoWeb.Api.ApiJSON

  action_fallback FantastodoWeb.Api.FallbackController

  def index(conn, _params) do
    json(conn, %{
      devices: Enum.map(Push.list_devices(conn.assigns.current_scope), &ApiJSON.device/1)
    })
  end

  def create(conn, params) do
    scope = conn.assigns.current_scope
    attrs = Map.take(params, ~w(provider token name))

    with {:ok, device} <- Push.register_device(scope, attrs, conn.assigns.api_session.id) do
      conn |> put_status(:created) |> json(%{device: ApiJSON.device(device)})
    end
  end

  @doc "Unregisters by token (sent in the body, since FCM tokens and URLs don't fit paths)."
  def delete(conn, %{"token" => token}) do
    Push.unregister_device(conn.assigns.current_scope, token)
    send_resp(conn, :no_content, "")
  end

  @doc "Sends a test notification to all the user's browsers and phones."
  def test(conn, _params) do
    count =
      Push.notify(conn.assigns.current_scope.user.id, %{
        "title" => "Fantastodo",
        "body" => "Notifications are working.",
        "url" => "/",
        "tag" => "test"
      })

    json(conn, %{delivered: count})
  end
end
