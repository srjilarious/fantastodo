defmodule FantastodoWeb.ApiSocket do
  @moduledoc """
  Realtime updates for API clients at `/api/socket/websocket?token=<access token>`.

  Channels:

    * `"lists"` - pushes `"lists_changed"` when the list tree or open counts change
    * `"list:<id>"` - pushes `"list_changed"` when anything in that list changes

  Payloads are hints; clients refetch what they show.
  """
  use Phoenix.Socket

  alias Fantastodo.Accounts.Scope
  alias Fantastodo.ApiAuth

  channel "lists", FantastodoWeb.ListsChannel
  channel "list:*", FantastodoWeb.ListsChannel

  @impl true
  def connect(%{"token" => token}, socket, _connect_info) when is_binary(token) do
    case ApiAuth.get_session_by_access_token(token) do
      nil -> :error
      session -> {:ok, assign(socket, :current_scope, Scope.for_user(session.user))}
    end
  end

  def connect(_params, _socket, _connect_info), do: :error

  @impl true
  def id(socket), do: "api_socket:#{socket.assigns.current_scope.user.id}"
end
