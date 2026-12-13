defmodule Fantastodo.Push do
  @moduledoc """
  Notifications sent to a user's browsers (Web Push) and, from M5, phones.

  `notify/2` takes a plain map:

      %{"title" => "Pay rent", "body" => "Due 9:00 AM · Home", "url" => "/lists/...", "tag" => "reminder:..."}

  and sends it to every subscription the user has. Browsers that have
  dropped a subscription are cleaned up as they answer 404/410.
  """
  import Ecto.Query, warn: false
  require Logger

  alias Fantastodo.Accounts.Scope
  alias Fantastodo.Push.{Subscription, WebPush}
  alias Fantastodo.Repo

  ## Browser subscriptions

  @doc "Saves (or refreshes) a browser subscription for the scope's user."
  def subscribe_browser(%Scope{user: user}, attrs) do
    %Subscription{user_id: user.id}
    |> Subscription.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace, [:user_id, :p256dh, :auth, :user_agent, :updated_at]},
      conflict_target: :endpoint,
      returning: true
    )
  end

  def unsubscribe_browser(%Scope{user: user}, endpoint) do
    Repo.delete_all(
      from s in Subscription, where: s.user_id == ^user.id and s.endpoint == ^endpoint
    )

    :ok
  end

  def list_browser_subscriptions(%Scope{user: user}) do
    Repo.all(from s in Subscription, where: s.user_id == ^user.id, order_by: s.inserted_at)
  end

  ## Sending

  @doc """
  Sends a notification to all of a user's browsers. Returns the number of
  subscriptions it reached.
  """
  def notify(user_id, %{} = notification) do
    payload = Jason.encode!(notification)

    subscriptions =
      if WebPush.enabled?(),
        do: Repo.all(from s in Subscription, where: s.user_id == ^user_id),
        else: []

    Enum.count(subscriptions, fn sub ->
      case WebPush.send(sub, payload) do
        :ok ->
          true

        {:error, :gone} ->
          Repo.delete(sub)
          false

        {:error, reason} ->
          Logger.warning("Web push to #{URI.parse(sub.endpoint).host} failed: #{inspect(reason)}")
          false
      end
    end)
  end
end
