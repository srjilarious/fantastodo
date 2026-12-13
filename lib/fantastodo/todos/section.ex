defmodule Fantastodo.Todos.Section do
  @moduledoc """
  An ordered group of items inside a list, e.g. "Costco" in "Groceries".
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "sections" do
    field :name, :string
    field :position, :integer, default: 0
    field :collapsed, :boolean, default: false
    field :todoist_id, :string

    belongs_to :list, Fantastodo.Todos.List
    has_many :items, Fantastodo.Todos.Item

    timestamps(type: :utc_datetime)
  end

  def changeset(section, attrs) do
    section
    |> cast(attrs, [:name])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 120)
  end
end
