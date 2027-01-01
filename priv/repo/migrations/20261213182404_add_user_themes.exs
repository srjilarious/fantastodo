defmodule Fantastodo.Repo.Migrations.AddUserThemes do
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :light_theme, :string, null: false, default: "light"
      add :dark_theme, :string, null: false, default: "dark"
    end
  end
end
