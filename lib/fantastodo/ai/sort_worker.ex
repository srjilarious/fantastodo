defmodule Fantastodo.Ai.SortWorker do
  @moduledoc """
  Runs one AI sort (`Fantastodo.Ai.sort/2`). Rate limits, server errors and
  network trouble are tried again (up to three attempts); anything else,
  or the last attempt, marks the item's sort as failed.
  """
  use Oban.Worker, queue: :ai, max_attempts: 3

  alias Fantastodo.{Accounts, Ai}
  alias Fantastodo.Accounts.Scope
  alias Fantastodo.Ai.Error

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"user_id" => user_id, "item_id" => item_id}} = job) do
    scope = user_id |> Accounts.get_user!() |> Scope.for_user()

    case Ai.sort(scope, item_id) do
      {:ok, _items} ->
        :ok

      {:cancel, reason} ->
        {:cancel, reason}

      {:error, %Error{} = error} ->
        if Error.retryable?(error) and job.attempt < job.max_attempts do
          {:error, error.message}
        else
          Ai.fail(scope, item_id, error)
          {:cancel, error.message}
        end
    end
  end

  # Quick retries: someone is waiting to see the items appear.
  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: 5 * attempt
end
