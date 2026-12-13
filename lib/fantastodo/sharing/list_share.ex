defmodule Fantastodo.Sharing.ListShare do
  @moduledoc """
  Gives a user access to a list and everything under it: `:view` (read
  only) or `:edit` (items and sections). Only the owner changes the list
  itself (name, nesting, sharing).
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "list_shares" do
    field :role, Ecto.Enum, values: [:view, :edit], default: :edit

    belongs_to :list, Fantastodo.Todos.List
    belongs_to :user, Fantastodo.Accounts.User
    belongs_to :invited_by, Fantastodo.Accounts.User

    timestamps(type: :utc_datetime)
  end
end
