defmodule Fantastodo.Repo.Migrations.AddRecurrenceAndReminders do
  use Ecto.Migration

  def change do
    # Minutes before the due time for the reminder added automatically when
    # an item gets a time. NULL turns automatic reminders off.
    alter table(:users) do
      add :auto_reminder_minutes, :integer, default: 0
    end

    alter table(:items) do
      add :recurrence, :map
    end

    create index(:items, [:due_date],
             name: :items_open_due_date_index,
             where: "due_date IS NOT NULL AND status <> 'done'"
           )

    # A reminder belongs to the user who set it. `fire_at` is computed from
    # the item's due date/time (relative) or `at` (absolute), in UTC.
    create table(:reminders, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :item_id, references(:items, type: :binary_id, on_delete: :delete_all), null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :kind, :string, null: false
      add :offset_minutes, :integer
      add :at, :utc_datetime
      add :fire_at, :utc_datetime
      add :sent_at, :utc_datetime
      add :todoist_id, :string

      timestamps(type: :utc_datetime)
    end

    create index(:reminders, [:item_id])
    create index(:reminders, [:fire_at], where: "sent_at IS NULL AND fire_at IS NOT NULL")
    create unique_index(:reminders, [:user_id, :todoist_id], where: "todoist_id IS NOT NULL")

    # Browser push subscriptions (Web Push).
    create table(:push_subscriptions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :endpoint, :text, null: false
      add :p256dh, :string, null: false
      add :auth, :string, null: false
      add :user_agent, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:push_subscriptions, [:endpoint])
    create index(:push_subscriptions, [:user_id])
  end
end
