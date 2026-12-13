defmodule Fantastodo.Push.Subscription do
  @moduledoc "A browser's Web Push subscription (from `PushManager.subscribe`)."
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "push_subscriptions" do
    field :endpoint, :string
    field :p256dh, :string
    field :auth, :string
    field :user_agent, :string

    belongs_to :user, Fantastodo.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def changeset(subscription, attrs) do
    subscription
    |> cast(attrs, [:endpoint, :p256dh, :auth, :user_agent])
    |> validate_required([:endpoint, :p256dh, :auth])
    |> validate_format(:endpoint, ~r/^https:\/\//)
    |> update_change(:user_agent, &(&1 && String.slice(&1, 0, 255)))
  end
end
