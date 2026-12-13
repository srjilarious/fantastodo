defmodule Fantastodo.Repo.Migrations.CreateTodos do
  use Ecto.Migration

  def change do
    create table(:lists, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :parent_id, references(:lists, type: :binary_id, on_delete: :delete_all)
      add :name, :string, null: false
      # "tasks", "checklist", "shopping" or "notes"
      add :kind, :string, null: false, default: "tasks"
      add :color, :string
      add :position, :integer, null: false, default: 0
      add :inbox, :boolean, null: false, default: false
      add :collapsed, :boolean, null: false, default: false
      add :archived_at, :utc_datetime
      add :todoist_id, :string

      timestamps(type: :utc_datetime)
    end

    create index(:lists, [:user_id, :parent_id, :position])
    create index(:lists, [:parent_id])
    create unique_index(:lists, [:user_id], where: "inbox", name: :lists_one_inbox_per_user)

    create unique_index(:lists, [:user_id, :todoist_id],
             where: "todoist_id IS NOT NULL",
             name: :lists_user_todoist_id
           )

    create table(:sections, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :list_id, references(:lists, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :position, :integer, null: false, default: 0
      add :collapsed, :boolean, null: false, default: false
      add :todoist_id, :string

      timestamps(type: :utc_datetime)
    end

    create index(:sections, [:list_id, :position])
    create unique_index(:sections, [:list_id, :todoist_id], where: "todoist_id IS NOT NULL")

    create table(:items, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :list_id, references(:lists, type: :binary_id, on_delete: :delete_all), null: false
      add :section_id, references(:sections, type: :binary_id, on_delete: :delete_all)
      add :created_by_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :title, :text, null: false
      add :body, :text
      # "todo", "in_progress", "blocked" or "done"
      add :status, :string, null: false, default: "todo"
      # 1 (highest) to 4 (none), as P1-P4 in the UI
      add :priority, :integer, null: false, default: 4
      # Shopping lists: how many to buy, and how often the item has been put
      # on the list (orders the "Past items" section).
      add :quantity, :integer, null: false, default: 1
      add :times_added, :integer, null: false, default: 1
      add :position, :integer, null: false, default: 0
      # Local to the owner's timezone
      add :due_date, :date
      add :due_time, :time
      add :completed_at, :utc_datetime
      add :labels, {:array, :string}, null: false, default: []
      # Raw Todoist recurrence text ("every 2 weeks on mon"), converted in M2
      add :todoist_recurrence, :string
      add :todoist_id, :string

      timestamps(type: :utc_datetime)
    end

    create index(:items, [:list_id, :section_id, :position])
    create index(:items, [:section_id])
    create index(:items, [:due_date])
    create unique_index(:items, [:list_id, :todoist_id], where: "todoist_id IS NOT NULL")

    create table(:item_events, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :item_id, references(:items, type: :binary_id, on_delete: :delete_all), null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      # "created", "status", "edited", "moved", "imported", "readded"
      add :kind, :string, null: false
      add :data, :map, null: false, default: %{}

      # Microseconds so events written in the same second keep their order.
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:item_events, [:item_id, :inserted_at])
  end
end
