defmodule Ueberauth.Strategy.OIDC do
  @moduledoc """
  Ueberauth strategy for any OpenID Connect provider (Authentik, Keycloak,
  Pocket ID, Authelia, Zitadel...). Endpoints come from the issuer's
  discovery document, so only the issuer URL, client id and secret are
  configured. See `Ueberauth.Strategy.OIDC.OAuth` and docs/self-hosting.md.

  The user's profile is read from the userinfo endpoint with the access
  token, which came straight from the provider over TLS, so the id_token
  signature isn't checked here.
  """

  use Ueberauth.Strategy,
    uid_field: :sub,
    default_scope: "openid email profile"

  alias Ueberauth.Auth.Credentials
  alias Ueberauth.Auth.Extra
  alias Ueberauth.Auth.Info
  alias Ueberauth.Strategy.OIDC.OAuth

  def handle_request!(conn) do
    params = [scope: option(conn, :default_scope)] |> with_state_param(conn)
    redirect!(conn, OAuth.authorize_url!(params, redirect_uri: callback_url(conn)))
  end

  def handle_callback!(%Plug.Conn{params: %{"code" => code}} = conn) do
    case OAuth.get_access_token([code: code], redirect_uri: callback_url(conn)) do
      {:ok, token} -> fetch_user(conn, token)
      {:error, {code, description}} -> set_errors!(conn, [error(code, description)])
    end
  end

  def handle_callback!(conn) do
    set_errors!(conn, [error("missing_code", "No code received")])
  end

  def handle_cleanup!(conn) do
    conn
    |> put_private(:oidc_user, nil)
    |> put_private(:oidc_token, nil)
  end

  def uid(conn) do
    uid_field = conn |> option(:uid_field) |> to_string()
    conn.private.oidc_user[uid_field]
  end

  def credentials(conn) do
    token = conn.private.oidc_token

    %Credentials{
      expires: token.expires_at != nil,
      expires_at: token.expires_at,
      scopes: String.split(token.other_params["scope"] || "", " ", trim: true),
      token_type: token.token_type,
      refresh_token: token.refresh_token,
      token: token.access_token
    }
  end

  def info(conn) do
    user = conn.private.oidc_user

    %Info{
      email: user["email"],
      name: user["name"] || user["preferred_username"],
      first_name: user["given_name"],
      last_name: user["family_name"],
      nickname: user["preferred_username"],
      image: user["picture"]
    }
  end

  def extra(conn) do
    %Extra{raw_info: %{user: conn.private.oidc_user}}
  end

  defp fetch_user(conn, token) do
    conn = put_private(conn, :oidc_token, token)

    case OAuth.get(token, OAuth.userinfo_url()) do
      {:ok, %OAuth2.Response{status_code: status, body: user}}
      when status in 200..299 and is_map(user) ->
        put_private(conn, :oidc_user, user)

      {:ok, %OAuth2.Response{status_code: status}} ->
        set_errors!(conn, [error("userinfo", "status #{status}")])

      {:error, %OAuth2.Response{status_code: status}} ->
        set_errors!(conn, [error("userinfo", "status #{status}")])

      {:error, %OAuth2.Error{reason: reason}} ->
        set_errors!(conn, [error("userinfo", inspect(reason))])
    end
  end

  defp option(conn, key) do
    Keyword.get(options(conn), key, Keyword.get(default_options(), key))
  end
end
