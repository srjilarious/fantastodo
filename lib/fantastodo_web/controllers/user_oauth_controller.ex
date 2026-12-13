defmodule FantastodoWeb.UserOauthController do
  @moduledoc """
  Google sign-in through Ueberauth. Google has verified the address, so an
  unknown email gets a new confirmed account.

  M4 adds jumboza's mobile flow (PKCE code handed back to the app).
  """
  use FantastodoWeb, :controller

  alias Fantastodo.Accounts
  alias FantastodoWeb.UserAuth

  plug :redirect_if_user_is_authenticated_plug
  plug Ueberauth

  def callback(%{assigns: %{ueberauth_auth: %{info: %{email: email}}}} = conn, _params)
      when is_binary(email) do
    case Accounts.get_or_register_oauth_user(email) do
      {:ok, user} ->
        UserAuth.log_in_user(conn, user, %{"remember_me" => "true"})

      {:error, _changeset} ->
        fail(conn)
    end
  end

  def callback(conn, _params), do: fail(conn)

  defp fail(conn) do
    conn
    |> put_flash(:error, "Google sign-in failed.")
    |> redirect(to: ~p"/users/log-in")
  end

  defp redirect_if_user_is_authenticated_plug(conn, _opts) do
    if conn.assigns.current_scope && conn.assigns.current_scope.user do
      conn |> redirect(to: ~p"/") |> halt()
    else
      conn
    end
  end

  @doc "Whether a Google client id is configured, so the sign-in button can be shown."
  def google_enabled? do
    config = Application.get_env(:ueberauth, Ueberauth.Strategy.Google.OAuth, [])
    config[:client_id] not in [nil, ""]
  end
end
