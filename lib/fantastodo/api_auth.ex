defmodule Fantastodo.ApiAuth do
  @moduledoc """
  Sign-in for the JSON API: token pairs (1-hour access token, 90-day refresh
  token that rotates on use) and the PKCE code that hands a browser SSO
  login back to the app. Only SHA-256 hashes of tokens and codes are stored.
  """
  import Ecto.Query, warn: false

  alias Fantastodo.Accounts.User
  alias Fantastodo.ApiAuth.{ApiSession, SsoCode}
  alias Fantastodo.Repo

  @access_seconds 60 * 60
  @refresh_days 90
  @sso_code_seconds 120

  @doc """
  Starts a session. Returns the raw tokens for the client:
  `%{access_token, refresh_token, access_expires_at, refresh_expires_at}`.
  """
  def create_session(%User{} = user, device_name \\ nil) do
    {tokens, attrs} = token_pair()

    %ApiSession{user_id: user.id, device_name: device_name && String.slice(device_name, 0, 255)}
    |> Ecto.Changeset.change(attrs)
    |> Repo.insert!()

    tokens
  end

  @doc "The live session (user preloaded) for a raw access token, or nil."
  def get_session_by_access_token(token) when is_binary(token) do
    now = DateTime.utc_now()

    Repo.one(
      from s in ApiSession,
        where: s.access_token_hash == ^hash(token) and s.access_expires_at > ^now,
        preload: [:user]
    )
  end

  def get_session_by_access_token(_), do: nil

  @doc "Records use, at most once a minute."
  def touch(%ApiSession{} = session) do
    now = DateTime.utc_now(:second)

    if session.last_used_at == nil or DateTime.diff(now, session.last_used_at) > 60 do
      Repo.update_all(from(s in ApiSession, where: s.id == ^session.id), set: [last_used_at: now])
    end

    :ok
  end

  @doc "Trades a refresh token for a new pair. `{:ok, tokens}` or `{:error, :invalid_refresh_token}`."
  def refresh(refresh_token) when is_binary(refresh_token) do
    now = DateTime.utc_now()

    case Repo.one(
           from s in ApiSession,
             where: s.refresh_token_hash == ^hash(refresh_token) and s.refresh_expires_at > ^now
         ) do
      nil ->
        {:error, :invalid_refresh_token}

      session ->
        {tokens, attrs} = token_pair()
        session |> Ecto.Changeset.change(attrs) |> Repo.update!()
        {:ok, tokens}
    end
  end

  def refresh(_), do: {:error, :invalid_refresh_token}

  def delete_session(%ApiSession{id: id}) do
    Repo.delete_all(from s in ApiSession, where: s.id == ^id)
    :ok
  end

  @doc "Issues a single-use SSO code for the app (valid for two minutes)."
  def create_sso_code(%User{} = user, code_challenge) when is_binary(code_challenge) do
    code = random_token()

    Repo.insert!(%SsoCode{
      user_id: user.id,
      code_hash: hash(code),
      code_challenge: code_challenge
    })

    code
  end

  @doc """
  Redeems an SSO code. `code_verifier` must hash (S256) to the stored
  challenge. Returns the user or nil.
  """
  def redeem_sso_code(code, verifier) when is_binary(code) and is_binary(verifier) do
    cutoff = DateTime.add(DateTime.utc_now(), -@sso_code_seconds, :second)

    with %SsoCode{} = sso <-
           Repo.one(
             from c in SsoCode,
               where: c.code_hash == ^hash(code) and c.inserted_at > ^cutoff,
               preload: [:user]
           ),
         true <- Plug.Crypto.secure_compare(pkce_s256(verifier), sso.code_challenge),
         {1, _} <- Repo.delete_all(from c in SsoCode, where: c.id == ^sso.id) do
      sso.user
    else
      _ -> nil
    end
  end

  def redeem_sso_code(_, _), do: nil

  @doc false
  def pkce_s256(verifier),
    do: :sha256 |> :crypto.hash(verifier) |> Base.url_encode64(padding: false)

  defp token_pair do
    now = DateTime.utc_now(:second)
    access = random_token()
    refresh = random_token()
    access_expires_at = DateTime.add(now, @access_seconds, :second)
    refresh_expires_at = DateTime.add(now, @refresh_days, :day)

    {%{
       access_token: access,
       refresh_token: refresh,
       access_expires_at: access_expires_at,
       refresh_expires_at: refresh_expires_at
     },
     %{
       access_token_hash: hash(access),
       access_expires_at: access_expires_at,
       refresh_token_hash: hash(refresh),
       refresh_expires_at: refresh_expires_at
     }}
  end

  defp random_token, do: 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
  defp hash(token), do: :crypto.hash(:sha256, token)
end
