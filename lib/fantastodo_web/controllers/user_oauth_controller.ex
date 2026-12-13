defmodule FantastodoWeb.UserOauthController do
  @moduledoc """
  Sign-in through Ueberauth: Google, and any OpenID Connect provider
  (`/auth/oidc`, e.g. Authentik). The provider has verified the address, so
  an unknown email gets a new confirmed account. Google sign-up follows
  `ALLOW_REGISTRATION`; OIDC always creates accounts, since the identity
  provider decides who gets in.

  An already logged-in user can go through it again, which is how sudo-mode
  reauthentication works when the password form is hidden.

  M4 adds jumboza's mobile flow (PKCE code handed back to the app).
  """
  use FantastodoWeb, :controller

  alias Fantastodo.Accounts
  alias FantastodoWeb.UserAuth

  plug Ueberauth

  def callback(%{assigns: %{ueberauth_auth: %{info: %{email: email}}}} = conn, %{
        "provider" => provider
      })
      when is_binary(email) do
    allow_new? = provider == "oidc" or Accounts.registration_open?()

    case Accounts.get_or_register_oauth_user(email, allow_new?) do
      {:ok, user} ->
        UserAuth.log_in_user(conn, user, %{"remember_me" => "true"})

      {:error, :registration_closed} ->
        fail(conn, "No account exists for #{email}, and sign-up is closed.")

      {:error, _changeset} ->
        fail(conn, "Sign-in failed.")
    end
  end

  def callback(conn, _params), do: fail(conn, "Sign-in failed.")

  defp fail(conn, message) do
    conn
    |> put_flash(:error, message)
    |> redirect(to: ~p"/users/log-in")
  end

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
