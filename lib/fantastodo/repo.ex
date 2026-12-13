defmodule Fantastodo.Repo do
  use Ecto.Repo,
    otp_app: :fantastodo,
    adapter: Ecto.Adapters.Postgres
end
