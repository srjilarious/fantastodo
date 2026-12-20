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

  defp validate_endpoint(changeset) do
    if get_field(changeset, :provider) == :unified_push,
      do: validate_format(changeset, :token, ~r/^https:\/\//, message: "must be an https URL"),
      else: changeset
  end
end
