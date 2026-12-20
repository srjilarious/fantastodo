defmodule FantastodoWeb.Api.AuthController do
  @moduledoc """
  API sign-in: email and password, or a browser SSO login whose PKCE code
  the app redeems here. Both return an access/refresh token pair.
  """
  use FantastodoWeb, :controller

  alias Fantastodo.{Accounts, ApiAuth}
  alias FantastodoWeb.Api.{ApiJSON, FallbackController}
  alias FantastodoWeb.UserOauthController

  @doc "Which sign-in methods this server offers, so the app shows the right buttons."
  def providers(conn, _params) do
    json(conn, %{
      password: not UserOauthController.oidc_only?(),
      google: UserOauthController.google_enabled?(),
      oidc: if(UserOauthController.oidc_enabled?(), do: %{name: UserOauthController.oidc_name()}),
      registration: Accounts.registration_open?()
    })
  end

  def login(conn, %{"email" => email, "password" => password} = params)
      when is_binary(email) and is_binary(password) do
    user = Accounts.get_user_by_email_and_password(email, password)

    cond do
      UserOauthController.oidc_only?() ->
        FallbackController.error(conn, :forbidden, "password_disabled", "Sign in with SSO")

      user == nil ->
        FallbackController.error(
          conn,
          :unauthorized,
          "invalid_credentials",
          "Invalid email or password"
        )

      true ->
        conn
        |> put_status(:created)
        |> json(ApiJSON.tokens(ApiAuth.create_session(user, params["device_name"])))
    end
  end

  def login(conn, _params),
    do:
      FallbackController.error(
        conn,
        :bad_request,
        "bad_request",
        "email and password are required"
      )

  def refresh(conn, %{"refresh_token" => token}) do
    case ApiAuth.refresh(token) do
      {:ok, tokens} ->
        json(conn, ApiJSON.tokens(tokens))

      {:error, code} ->
        FallbackController.error(conn, :unauthorized, to_string(code), "Sign in again")
    end
  end

  def refresh(conn, _params),
    do: FallbackController.error(conn, :bad_request, "bad_request", "refresh_token is required")

  @doc "Trades the code from `/auth/:provider?client=mobile` for tokens."
  def sso_token(conn, %{"code" => code, "code_verifier" => verifier} = params) do
    case ApiAuth.redeem_sso_code(code, verifier) do
      nil ->
        FallbackController.error(
          conn,
          :unauthorized,
          "invalid_code",
          "Sign-in expired, try again"
        )

      user ->
        conn
        |> put_status(:created)
        |> json(ApiJSON.tokens(ApiAuth.create_session(user, params["device_name"])))
    end
  end

  def sso_token(conn, _params),
    do:
      FallbackController.error(
        conn,
        :bad_request,
        "bad_request",
        "code and code_verifier are required"
      )

  def logout(conn, _params) do
    ApiAuth.delete_session(conn.assigns.api_session)
    send_resp(conn, :no_content, "")
  end
end
