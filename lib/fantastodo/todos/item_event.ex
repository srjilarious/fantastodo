defmodule Fantastodo.Todos.ItemEvent do
  @moduledoc """
  One entry in an item's history: creation, status changes (including
  completions), edits, moves, imports and shopping items added back. `data` holds the details, e.g.
  `%{"from" => "todo", "to" => "done"}` for a status change.
  """
  use Ecto.Schema

  @kinds [:created, :status, :edited, :moved, :imported, :readded]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "item_events" do
    field :kind, Ecto.Enum, values: @kinds
    field :data, :map, default: %{}

    belongs_to :item, Fantastodo.Todos.Item
    belongs_to :user, Fantastodo.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
