defmodule Fantastodo.Repo.Migrations.AddAiSorting do
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :ai_provider, :string
      add :ai_model, :string
      # AES-256-GCM: nonce <> tag <> ciphertext (see Fantastodo.Ai.Vault).
      add :ai_api_key_encrypted, :binary
    end

    # "pending" while an AI sort is queued, "failed" if the last one failed.
    alter table(:items) do
      add :ai_sort, :string
    end
  end
end
