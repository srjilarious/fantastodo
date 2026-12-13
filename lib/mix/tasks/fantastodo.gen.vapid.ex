defmodule Mix.Tasks.Fantastodo.Gen.Vapid do
  @shortdoc "Generates a VAPID key pair for browser push notifications"
  @moduledoc """
  Prints a new VAPID key pair for Web Push:

      mix fantastodo.gen.vapid

  Set them as `VAPID_PUBLIC_KEY` and `VAPID_PRIVATE_KEY` (plus
  `VAPID_SUBJECT`, e.g. `mailto:you@example.com`). Changing the keys later
  invalidates every browser subscription.
  """
  use Mix.Task

  @impl true
  def run(_args) do
    {public, private} = Fantastodo.Push.WebPush.generate_keys()

    Mix.shell().info("""
    VAPID_PUBLIC_KEY=#{public}
    VAPID_PRIVATE_KEY=#{private}
    VAPID_SUBJECT=mailto:you@example.com
    """)
  end
end
