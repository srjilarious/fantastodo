defmodule Fantastodo.Reminders.SweepWorker do
  @moduledoc "Runs every minute (Oban cron): queues delivery for reminders that are due."
  use Oban.Worker, queue: :reminders, max_attempts: 1

  alias Fantastodo.Reminders

  @impl Oban.Worker
  def perform(_job) do
    Reminders.claim_due()
    |> Enum.map(&Fantastodo.Reminders.DeliverWorker.new(%{"reminder_id" => &1.id}))
    |> Oban.insert_all()

    :ok
  end
end
