defmodule Fantastodo.Sharing do
  @moduledoc """
  Sharing lists with other people.

  Sharing is by email. An address that already has an account gets the
  share right away (plus an email and a push notification); any other
  address gets an invite email whose link creates the share once the
  recipient is logged in. Only a list's owner manages its sharing, and the
  Inbox can't be shared.

  Read and write access for shared lists is enforced in `Fantastodo.Todos`.
  """
  import Ecto.Query, warn: false

  alias Fantastodo.Accounts
  alias Fantastodo.Accounts.{Scope, User}
  alias Fantastodo.Repo
  alias Fantastodo.Sharing.{ListInvite, ListShare, Notifier}
  alias Fantastodo.Todos
  alias Fantastodo.Todos.{ForbiddenError, List}

  @invite_days 30

  defp owned_list!(scope, %List{} = list) do
    list = Todos.get_list!(scope, list.id)
    if Todos.role(scope, list) != :owner, do: raise(ForbiddenError, "Only the owner can share.")
    list
  end

  @doc """
  The shares and pending invites made directly on a list (owner only):
  `%{shares: [%ListShare{user: ...}], invites: [%ListInvite{}]}`.
  """
  def list_sharing(%Scope{} = scope, %List{} = list) do
    list = owned_list!(scope, list)

    %{
      shares:
        Repo.all(
          from s in ListShare,
            where: s.list_id == ^list.id,
            order_by: s.inserted_at,
            preload: [:user]
        ),
      invites:
        Repo.all(
          from i in ListInvite,
            where: i.list_id == ^list.id and is_nil(i.accepted_at),
            order_by: i.inserted_at
        )
    }
  end

  @doc """
  Shares a list with an email address. `url_fun` builds links: it gets
  `{:list, list_id}` or `{:invite, token}`.

  Returns `{:ok, :shared}`, `{:ok, :invited}` or `{:error, reason}` where
  reason is `:inbox`, `:self`, `:invalid_email` or `:already_shared`.
  """
  def share_list(%Scope{user: user} = scope, %List{} = list, email, role, url_fun)
      when role in [:view, :edit] do
    list = owned_list!(scope, list)
    email = email |> to_string() |> String.trim() |> String.downcase()

    cond do
      list.inbox ->
        {:error, :inbox}

      not Regex.match?(~r/^[^@,;\s]+@[^@,;\s]+$/, email) ->
        {:error, :invalid_email}

      email == String.downcase(user.email) ->
        {:error, :self}

      true ->
        case Accounts.get_user_by_email(email) do
          %User{} = recipient -> share_with_user(user, list, recipient, role, url_fun)
          nil -> invite(user, list, email, role, url_fun)
        end
    end
  end

  defp share_with_user(inviter, list, recipient, role, url_fun) do
    if Repo.exists?(
         from s in ListShare, where: s.list_id == ^list.id and s.user_id == ^recipient.id
       ) do
      {:error, :already_shared}
    else
      Repo.insert!(%ListShare{
        list_id: list.id,
        user_id: recipient.id,
        role: role,
        invited_by_id: inviter.id
      })

      url = url_fun.({:list, list.id})
      Notifier.deliver_shared(recipient.email, list.name, User.display_name(inviter), url)

      Fantastodo.Push.notify(recipient.id, %{
        "title" => "#{User.display_name(inviter)} shared a list with you",
        "body" => list.name,
        "url" => "/lists/#{list.id}",
        "tag" => "shared:#{list.id}"
      })

      broadcast_change(list, recipient.id)
      {:ok, :shared}
    end
  end

  defp invite(inviter, list, email, role, url_fun) do
    token = :crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false)

    Repo.insert!(%ListInvite{
      list_id: list.id,
      email: email,
      role: role,
      token_hash: hash(token),
      invited_by_id: inviter.id
    })

    Notifier.deliver_invite(
      email,
      list.name,
      User.display_name(inviter),
      url_fun.({:invite, token})
    )

    {:ok, :invited}
  end

  @doc "Changes a member's role (owner only)."
  def update_share_role(%Scope{} = scope, share_id, role) when role in [:view, :edit] do
    share = Repo.get!(ListShare, share_id) |> Repo.preload(:list)
    owned_list!(scope, share.list)

    share
    |> Ecto.Changeset.change(role: role)
    |> Repo.update()
    |> tap(fn _ -> broadcast_change(share.list, share.user_id) end)
  end

  @doc "Removes a member (owner only)."
  def remove_share(%Scope{} = scope, share_id) do
    share = Repo.get!(ListShare, share_id) |> Repo.preload(:list)
    owned_list!(scope, share.list)
    Repo.delete!(share)
    broadcast_change(share.list, share.user_id)
    :ok
  end

  @doc "Cancels a pending invite (owner only)."
  def revoke_invite(%Scope{} = scope, invite_id) do
    invite = Repo.get!(ListInvite, invite_id) |> Repo.preload(:list)
    owned_list!(scope, invite.list)
    Repo.delete!(invite)
    :ok
  end

  @doc "Removes the scope's own share of a list."
  def leave_list(%Scope{user: user}, %List{id: list_id} = list) do
    Repo.delete_all(from s in ListShare, where: s.list_id == ^list_id and s.user_id == ^user.id)
    broadcast_change(list, user.id)
    :ok
  end

  @doc "A pending, unexpired invite by its emailed token, with its list and inviter."
  def get_invite_by_token(token) when is_binary(token) do
    cutoff = DateTime.add(DateTime.utc_now(), -@invite_days, :day)

    Repo.one(
      from i in ListInvite,
        where: i.token_hash == ^hash(token) and is_nil(i.accepted_at),
        where: i.inserted_at > ^cutoff,
        preload: [:list, :invited_by]
    )
  end

  @doc """
  Accepts an invite for the logged-in user. Returns `{:ok, list}` or
  `{:error, :invalid}`. Accepting an invite to your own list just marks it
  used.
  """
  def accept_invite(%Scope{user: user}, token) do
    case get_invite_by_token(token) do
      nil ->
        {:error, :invalid}

      invite ->
        Repo.transaction(fn ->
          Repo.update!(Ecto.Changeset.change(invite, accepted_at: DateTime.utc_now(:second)))

          if invite.list.user_id != user.id do
            Repo.insert!(
              %ListShare{
                list_id: invite.list_id,
                user_id: user.id,
                role: invite.role,
                invited_by_id: invite.invited_by_id
              },
              on_conflict: :nothing,
              conflict_target: [:list_id, :user_id]
            )
          end
        end)

        broadcast_change(invite.list, user.id)
        {:ok, invite.list}
    end
  end

  @doc "Whether the user shares any list, or has any shared with them."
  def any_sharing?(%Scope{user: user}) do
    Repo.exists?(
      from s in ListShare,
        join: l in List,
        on: l.id == s.list_id,
        where: s.user_id == ^user.id or l.user_id == ^user.id
    )
  end

  @doc """
  Email addresses the user has shared with, or been shared by, for
  suggestions in the share form.
  """
  def contacts(%Scope{user: user}) do
    shared_with =
      from s in ListShare,
        join: l in List,
        on: l.id == s.list_id,
        join: u in User,
        on: u.id == s.user_id,
        where: l.user_id == ^user.id,
        select: u.email

    shared_by =
      from s in ListShare,
        join: l in List,
        on: l.id == s.list_id,
        join: u in User,
        on: u.id == l.user_id,
        where: s.user_id == ^user.id,
        select: u.email

    (Repo.all(shared_with) ++ Repo.all(shared_by)) |> Enum.uniq() |> Enum.sort()
  end

  defp broadcast_change(list, member_id) do
    for user_id <- [list.user_id, member_id] do
      Phoenix.PubSub.broadcast(Fantastodo.PubSub, "lists:#{user_id}", :lists_changed)
    end

    Phoenix.PubSub.broadcast(Fantastodo.PubSub, "list:#{list.id}", {:list_changed, list.id})
  end

  defp hash(token), do: :crypto.hash(:sha256, token)
end
