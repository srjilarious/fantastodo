defmodule Fantastodo.Todos.ItemEvent do
  @moduledoc """
  One entry in an item's history: creation, status changes (including
  completions), edits, moves, imports and shopping items added back.
  `data` holds the details, e.g. `%{"from" => "todo", "to" => "done"}` for a
  status change. A repeating item that is finished gets a `:completed`
  event (`%{"due_date" => ..., "next_due_date" => ...}`) instead of
  becoming done, so its completions live only here. `:ai_sort` records an
  AI sort being asked for (`%{"state" => "pending"}`) or failing
  (`%{"state" => "failed", "reason" => ...}`).
  """
  use Ecto.Schema

  @kinds [
    :created,
    :status,
    :completed,
    :edited,
    :moved,
    :imported,
    :readded,
    :assigned,
    :ai_sort
  ]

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
