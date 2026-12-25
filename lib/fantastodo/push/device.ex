defmodule Fantastodo.Push.Device do
  @moduledoc """
  A phone that gets push notifications: `:fcm` with a Firebase registration
  token, or `:unified_push` with the endpoint URL from the user's
  distributor (ntfy and friends).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "devices" do
    field :provider, Ecto.Enum, values: [:fcm, :unified_push]
    field :token, :string
    field :name, :string

    belongs_to :user, Fantastodo.Accounts.User
    belongs_to :api_session, Fantastodo.ApiAuth.ApiSession

    timestamps(type: :utc_datetime)
  end

  def changeset(device, attrs) do
    device
    |> cast(attrs, [:provider, :token, :name])
    |> validate_required([:provider, :token])
    |> validate_length(:token, max: 4096)
    |> validate_length(:name, max: 255)
    |> validate_endpoint()
  end

  # UnifiedPush endpoints are URLs the server will POST to. https only,
  # unless the instance allows plain http (e.g. ntfy on a home LAN).
  defp validate_endpoint(changeset) do
    cond do
      get_field(changeset, :provider) != :unified_push ->
        changeset

      allow_http?() ->
        validate_format(changeset, :token, ~r/^https?:\/\//, message: "must be an http(s) URL")

      true ->
        validate_format(changeset, :token, ~r/^https:\/\//, message: "must be an https URL")
    end
  end

  defp allow_http? do
    Application.get_env(:fantastodo, Fantastodo.Push.UnifiedPush, [])
    |> Keyword.get(:allow_http, false)
  end
end
