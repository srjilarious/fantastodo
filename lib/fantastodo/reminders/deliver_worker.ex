defmodule Fantastodo.Reminders.DeliverWorker do
  @moduledoc "Sends one reminder's push notification."
  use Oban.Worker, queue: :reminders, max_attempts: 3

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"reminder_id" => id}}) do
    Fantastodo.Reminders.deliver(id)
  end
end
