defmodule FantastodoWeb.UserOauthController do
  @moduledoc """
  Sign-in through Ueberauth: Google, and any OpenID Connect provider
  (`/auth/oidc`, e.g. Authentik). The provider has verified the address, so
  an unknown email gets a new confirmed account. Google sign-up follows
  `ALLOW_REGISTRATION`; OIDC always creates accounts, since the identity
  provider decides who gets in.

  An already logged-in user can go through it again, which is how sudo-mode
  reauthentication works when the password form is hidden.

  The Android app signs in through the same routes: it opens
  `/auth/:provider?client=mobile&code_challenge=<S256 challenge>` in a
  browser tab, and instead of logging the browser in, the callback
  redirects to `fantastodo://auth/callback?code=...`. The app trades the
  code and its PKCE verifier for API tokens at `POST /api/auth/sso/token`.
  Another app that claimed the scheme can catch the redirect but can't
  redeem the code without the verifier.
  """
  use FantastodoWeb, :controller

  alias Fantastodo.{Accounts, ApiAuth}
  alias FantastodoWeb.UserAuth

  @mobile_redirect "fantastodo://auth/callback"

  plug :remember_client when action == :request
  plug Ueberauth

  def callback(%{assigns: %{ueberauth_auth: %{info: %{email: email}}}} = conn, %{
        "provider" => provider
      })
      when is_binary(email) do
    allow_new? = provider == "oidc" or Accounts.registration_open?()

    case Accounts.get_or_register_oauth_user(email, allow_new?) do
      {:ok, user} ->
        if mobile_flow?(conn) do
          code = ApiAuth.create_sso_code(user, get_session(conn, :oauth_code_challenge))

          conn
          |> clear_mobile_flow()
          |> redirect(external: mobile_redirect(code: code))
        else
          UserAuth.log_in_user(conn, user, %{"remember_me" => "true"})
        end

      {:error, :registration_closed} ->
        fail(conn, "No account exists for #{email}, and sign-up is closed.")

      {:error, _changeset} ->
        fail(conn, "Sign-in failed.")
    end
  end

  def callback(conn, _params), do: fail(conn, "Sign-in failed.")

  defp fail(conn, message) do
    if mobile_flow?(conn) do
      conn
      |> clear_mobile_flow()
      |> redirect(external: mobile_redirect(error: "sign_in_failed", message: message))
    else
      conn
      |> put_flash(:error, message)
      |> redirect(to: ~p"/users/log-in")
    end
  end

  ## Mobile flow

  defp remember_client(conn, _opts) do
    case conn.params do
      %{"client" => "mobile", "code_challenge" => challenge}
      when is_binary(challenge) and byte_size(challenge) in 43..128 ->
        conn
        |> put_session(:oauth_client, "mobile")
        |> put_session(:oauth_code_challenge, challenge)

      %{"client" => "mobile"} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(:bad_request, "code_challenge is required for app sign-in")
        |> halt()

      _ ->
        clear_mobile_flow(conn)
    end
  end

  defp mobile_flow?(conn), do: get_session(conn, :oauth_client) == "mobile"

  defp clear_mobile_flow(conn) do
    conn
    |> delete_session(:oauth_client)
    |> delete_session(:oauth_code_challenge)
  end

  defp mobile_redirect(params), do: @mobile_redirect <> "?" <> URI.encode_query(params)

  @doc "Whether a Google client id is configured, so the sign-in button can be shown."
  def google_enabled? do
    config = Application.get_env(:ueberauth, Ueberauth.Strategy.Google.OAuth, [])
    config[:client_id] not in [nil, ""]
  end

  @doc "Whether an OpenID Connect provider is configured."
  def oidc_enabled?, do: Ueberauth.Strategy.OIDC.OAuth.enabled?()

  @doc "The OIDC button label, e.g. \"Authentik\"."
  def oidc_name, do: Ueberauth.Strategy.OIDC.OAuth.provider_name()

  @doc "Whether the password and magic link forms are hidden (`OIDC_ONLY`)."
  def oidc_only?, do: oidc_enabled?() and Application.get_env(:fantastodo, :oidc_only, false)
end
