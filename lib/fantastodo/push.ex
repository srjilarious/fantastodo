defmodule Fantastodo.Push do
  @moduledoc """
  Notifications sent to a user's browsers (Web Push) and phones (FCM or
  UnifiedPush devices registered through the API).

  `notify/2` takes a plain map:

      %{"title" => "Pay rent", "body" => "Due 9:00 AM · Home", "url" => "/lists/...", "tag" => "reminder:..."}

  and sends it to every subscription the user has. Browsers that have
  dropped a subscription are cleaned up as they answer 404/410.
  """
  import Ecto.Query, warn: false
  require Logger

  alias Fantastodo.Accounts.Scope
  alias Fantastodo.Push.{Device, FCM, Subscription, UnifiedPush, WebPush}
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

  ## Phones

  @doc """
  Registers (or moves) a phone's push token for the scope's user. A token
  seen before on another account moves to this one.
  """
  def register_device(%Scope{user: user}, attrs, api_session_id \\ nil) do
    %Device{user_id: user.id, api_session_id: api_session_id}
    |> Device.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace, [:user_id, :api_session_id, :provider, :name, :updated_at]},
      conflict_target: :token,
      returning: true
    )
  end

  def unregister_device(%Scope{user: user}, token) do
    Repo.delete_all(from d in Device, where: d.user_id == ^user.id and d.token == ^token)
    :ok
  end

  def list_devices(%Scope{user: user}) do
    Repo.all(from d in Device, where: d.user_id == ^user.id, order_by: d.inserted_at)
  end

  ## Sending

  @doc """
  Sends a notification to all of a user's browsers and phones. Returns the
  number of them it reached. Subscriptions and devices that the push
  service reports as gone are deleted.
  """
  def notify(user_id, %{} = notification) do
    payload = Jason.encode!(notification)

    subscriptions =
      if WebPush.enabled?(),
        do: Repo.all(from s in Subscription, where: s.user_id == ^user_id),
        else: []

    devices = Repo.all(from d in Device, where: d.user_id == ^user_id)

    browser_count =
      Enum.count(subscriptions, &deliver(&1, WebPush.send(&1, payload), &1.endpoint))

    device_count =
      Enum.count(devices, fn device ->
        result =
          case device.provider do
            :fcm ->
              if FCM.enabled?(), do: FCM.send(device.token, payload), else: {:error, :fcm_off}

            :unified_push ->
              UnifiedPush.send(device.token, payload)
          end

        deliver(device, result, if(device.provider == :fcm, do: "fcm", else: device.token))
      end)

    browser_count + device_count
  end

  defp deliver(_record, :ok, _where), do: true
  defp deliver(_record, {:error, :fcm_off}, _where), do: false

  defp deliver(record, {:error, :gone}, _where) do
    Repo.delete(record)
    false
  end

  defp deliver(_record, {:error, reason}, where) do
    host = URI.parse(where).host || where
    Logger.warning("Push to #{host} failed: #{inspect(reason)}")
    false
  end
end
