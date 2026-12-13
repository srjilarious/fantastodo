defmodule Fantastodo.Reminders.Reminder do
  @moduledoc """
  A reminder on an item, for the user who set it.

    * `:relative`: `offset_minutes` before the item's due time (or before
      9:00 on the due date
      when the item has no time). Moves with the item, including when a
      repeating item rolls forward.
    * `:absolute`: at the fixed UTC time `at`.

  `fire_at` is the computed UTC send time (nil when a relative reminder's
  item has no due date) and `sent_at` marks it delivered.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @default_time ~T[09:00:00]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "reminders" do
    field :kind, Ecto.Enum, values: [:relative, :absolute]
    field :offset_minutes, :integer
    field :at, :utc_datetime
    field :fire_at, :utc_datetime
    field :sent_at, :utc_datetime
    field :todoist_id, :string

    belongs_to :item, Fantastodo.Todos.Item
    belongs_to :user, Fantastodo.Accounts.User

    timestamps(type: :utc_datetime)
  end

  @doc "When a relative reminder fires on a date-only item, before the offset."
  def default_time, do: @default_time

  def changeset(reminder, attrs) do
    reminder
    |> cast(attrs, [:kind, :offset_minutes, :at])
    |> validate_required([:kind])
    |> validate_kind()
  end

  defp validate_kind(changeset) do
    case get_field(changeset, :kind) do
      :relative ->
        changeset
        |> validate_required([:offset_minutes])
        |> validate_number(:offset_minutes,
          greater_than_or_equal_to: 0,
          less_than_or_equal_to: 60 * 24 * 30
        )
        |> put_change(:at, nil)

      :absolute ->
        changeset |> validate_required([:at]) |> put_change(:offset_minutes, nil)

      _ ->
        changeset
    end
  end
end
