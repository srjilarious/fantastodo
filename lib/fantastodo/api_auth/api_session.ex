defmodule Fantastodo.ApiAuth.ApiSession do
  @moduledoc """
  A signed-in API client (the Android app). The short-lived access token is
  the bearer token on every request and on the socket; the long-lived
  refresh token only mints a new pair. Refreshing rotates both, so a leaked
  refresh token stops working once the real device refreshes.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "api_sessions" do
    field :access_token_hash, :binary, redact: true
    field :access_expires_at, :utc_datetime
    field :refresh_token_hash, :binary, redact: true
    field :refresh_expires_at, :utc_datetime
    field :device_name, :string
    field :last_used_at, :utc_datetime

    belongs_to :user, Fantastodo.Accounts.User

    timestamps(type: :utc_datetime)
  end
end
