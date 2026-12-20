defmodule Fantastodo.Repo.Migrations.AddApiSessionsAndDevices do
  use Ecto.Migration

  def change do
    # A signed-in app. Only SHA-256 hashes of the tokens are stored.
    create table(:api_sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :access_token_hash, :binary, null: false
      add :access_expires_at, :utc_datetime, null: false
      add :refresh_token_hash, :binary, null: false
      add :refresh_expires_at, :utc_datetime, null: false
      add :device_name, :string
      add :last_used_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:api_sessions, [:access_token_hash])
    create unique_index(:api_sessions, [:refresh_token_hash])
    create index(:api_sessions, [:user_id])

    # Single-use codes handing an SSO login in the browser back to the app
    # (PKCE: the app proves it holds the verifier).
    create table(:api_sso_codes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :code_hash, :binary, null: false
      add :code_challenge, :string, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:api_sso_codes, [:code_hash])

    # Phones that get push notifications: an FCM registration token, or a
    # UnifiedPush endpoint URL.
    create table(:devices, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :api_session_id, references(:api_sessions, type: :binary_id, on_delete: :delete_all)
      add :provider, :string, null: false
      add :token, :text, null: false
      add :name, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:devices, [:token])
    create index(:devices, [:user_id])
  end
end
