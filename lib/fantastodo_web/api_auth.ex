defmodule FantastodoWeb.ApiAuth do
  @moduledoc """
  Bearer-token authentication for the JSON API. Clients send
  `Authorization: Bearer <access_token>`; on success the conn gets
  `:current_scope` (like the web side) and `:api_session`.
  """
  import Plug.Conn
  import Phoenix.Controller

  alias Fantastodo.Accounts.Scope
  alias Fantastodo.ApiAuth

  def fetch_api_scope(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         %{} = session <- ApiAuth.get_session_by_access_token(String.trim(token)) do
      ApiAuth.touch(session)

      conn
      |> assign(:current_scope, Scope.for_user(session.user))
      |> assign(:api_session, session)
    else
      _ -> conn |> assign(:current_scope, nil) |> assign(:api_session, nil)
    end
  end

  def require_api_scope(conn, _opts) do
    if conn.assigns.current_scope do
      conn
    else
      conn
      |> put_resp_header("www-authenticate", ~s(Bearer realm="fantastodo"))
      |> put_status(:unauthorized)
      |> json(%{error: %{code: "unauthorized", message: "Missing or expired access token"}})
      |> halt()
    end
  end
end
