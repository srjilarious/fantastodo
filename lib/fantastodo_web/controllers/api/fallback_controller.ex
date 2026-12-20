defmodule FantastodoWeb.Api.FallbackController do
  @moduledoc "Turns `{:error, _}` results from API actions into JSON errors."
  use FantastodoWeb, :controller

  alias FantastodoWeb.Api.ApiJSON

  def call(conn, {:error, %Ecto.Changeset{} = changeset}) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{
      error: %{code: "invalid", message: "Validation failed", fields: ApiJSON.errors(changeset)}
    })
  end

  def call(conn, {:error, :not_found}), do: error(conn, :not_found, "not_found", "Not found")

  def call(conn, {:error, code}) when is_atom(code),
    do: error(conn, :unprocessable_entity, to_string(code), Phoenix.Naming.humanize(code))

  def error(conn, status, code, message) do
    conn
    |> put_status(status)
    |> json(%{error: %{code: code, message: message}})
  end
end
