defmodule Fantastodo.Repo.Migrations.AddSharing do
  use Ecto.Migration

  def change do
    alter table(:items) do
      add :assignee_id, references(:users, type: :binary_id, on_delete: :nilify_all)
    end

    create index(:items, [:assignee_id], where: "assignee_id IS NOT NULL")

    # A share covers the list and every list under it.
    create table(:list_shares, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :list_id, references(:lists, type: :binary_id, on_delete: :delete_all), null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :role, :string, null: false, default: "edit"
      add :invited_by_id, references(:users, type: :binary_id, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create unique_index(:list_shares, [:list_id, :user_id])
    create index(:list_shares, [:user_id])

    # An emailed invite for an address with no account yet. The link holds
    # the raw token; only its hash is stored.
    create table(:list_invites, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :list_id, references(:lists, type: :binary_id, on_delete: :delete_all), null: false
      add :email, :citext, null: false
      add :role, :string, null: false, default: "edit"
      add :token_hash, :binary, null: false
      add :invited_by_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :accepted_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:list_invites, [:token_hash])
    create index(:list_invites, [:list_id])
  end
end
