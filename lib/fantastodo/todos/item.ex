defmodule Fantastodo.Todos.Item do
  @moduledoc """
  A todo item (or a note, in a notes list).

  `due_date` and `due_time` are local to the owner's timezone. `priority`
  runs from 1 (highest) to 4 (none), shown as P1-P4.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @statuses [:todo, :in_progress, :blocked, :done]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "items" do
    field :title, :string
    field :body, :string
    field :status, Ecto.Enum, values: @statuses, default: :todo
    field :priority, :integer, default: 4
    field :quantity, :integer, default: 1
    field :times_added, :integer, default: 1
    field :position, :integer, default: 0
    field :due_date, :date
    field :due_time, :time
    field :completed_at, :utc_datetime
    field :labels, {:array, :string}, default: []
    field :todoist_recurrence, :string
    field :todoist_id, :string

    belongs_to :list, Fantastodo.Todos.List
    belongs_to :section, Fantastodo.Todos.Section
    belongs_to :created_by, Fantastodo.Accounts.User
    has_many :events, Fantastodo.Todos.ItemEvent

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  @doc "Changeset for the fields a user edits directly (not status or placement)."
  def changeset(item, attrs) do
    item
    |> cast(attrs, [:title, :body, :priority, :due_date, :due_time, :quantity])
    |> update_change(:title, &String.trim/1)
    |> validate_required([:title])
    |> validate_length(:title, max: 500)
    |> validate_inclusion(:priority, 1..4)
    |> validate_number(:quantity, greater_than: 0, less_than: 1000)
    |> clear_time_without_date()
  end

  @doc "Changes the status, keeping `completed_at` in step with it."
  def status_changeset(item, status) when status in @statuses do
    completed_at =
      cond do
        status == :done and item.status == :done -> item.completed_at
        status == :done -> DateTime.utc_now(:second)
        true -> nil
      end

    change(item, status: status, completed_at: completed_at)
  end

  # A time on its own means nothing, so drop it when the date is cleared.
  defp clear_time_without_date(changeset) do
    if get_field(changeset, :due_date) == nil do
      put_change(changeset, :due_time, nil)
    else
      changeset
    end
  end
end
