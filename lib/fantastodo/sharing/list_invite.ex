defmodule Fantastodo.Sharing.ListInvite do
  @moduledoc """
  A pending share for an email address without an account. The emailed
  link carries a random token; only its SHA-256 hash is stored. Whoever
  opens the link while logged in (after signing up, if needed) gets the
  share.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "list_invites" do
    field :email, :string
    field :role, Ecto.Enum, values: [:view, :edit], default: :edit
    field :token_hash, :binary, redact: true
    field :accepted_at, :utc_datetime

    belongs_to :list, Fantastodo.Todos.List
    belongs_to :invited_by, Fantastodo.Accounts.User

    timestamps(type: :utc_datetime)
  end
end
