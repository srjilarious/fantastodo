defmodule Fantastodo.Todos.List do
  @moduledoc """
  A list of items. Lists form a tree (`parent_id`) per user, and each user
  has exactly one Inbox list.

  Kinds:

    * `:tasks` - the normal list
    * `:checklist` - done items hide, and the list can be reset to all todo
    * `:shopping` - items have a quantity; checked-off items become "past
      items", ordered by how often they've been added, and can be added
      back with one tap
    * `:notes` - items are documents, shown without a status bubble
  """
  use Ecto.Schema
  import Ecto.Changeset

  @kinds [:tasks, :checklist, :shopping, :notes]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "lists" do
    field :name, :string
    field :kind, Ecto.Enum, values: @kinds, default: :tasks
    field :color, :string
    field :position, :integer, default: 0
    field :inbox, :boolean, default: false
    field :collapsed, :boolean, default: false
    field :archived_at, :utc_datetime
    field :todoist_id, :string

    belongs_to :user, Fantastodo.Accounts.User
    belongs_to :parent, __MODULE__
    has_many :children, __MODULE__, foreign_key: :parent_id
    has_many :sections, Fantastodo.Todos.Section
    has_many :items, Fantastodo.Todos.Item

    timestamps(type: :utc_datetime)
  end

  def kinds, do: @kinds

  @doc "Changeset for the fields a user edits directly."
  def changeset(list, attrs) do
    list
    |> cast(attrs, [:name, :kind, :color])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 120)
  end
end
