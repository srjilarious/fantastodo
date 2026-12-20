defmodule Fantastodo.ApiAuth.SsoCode do
  @moduledoc "A single-use code from a browser SSO login, redeemed by the app with its PKCE verifier."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "api_sso_codes" do
    field :code_hash, :binary, redact: true
    field :code_challenge, :string

    belongs_to :user, Fantastodo.Accounts.User

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
