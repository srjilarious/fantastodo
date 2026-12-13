defmodule FantastodoWeb.InviteLive do
  @moduledoc """
  Accepting an emailed list invite (`/invites/:token`). Lives in the
  `:require_authenticated_user` live_session, so someone without an account
  is sent to log in (or sign up) and comes back here afterwards.
  """
  use FantastodoWeb, :live_view

  alias Fantastodo.Accounts.User
  alias Fantastodo.Sharing

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    {:ok, assign(socket, token: token, invite: Sharing.get_invite_by_token(token))}
  end

  @impl true
  def handle_event("accept", _params, socket) do
    case Sharing.accept_invite(socket.assigns.current_scope, socket.assigns.token) do
      {:ok, list} ->
        {:noreply,
         socket
         |> put_flash(:info, "\"#{list.name}\" is now in your sidebar.")
         |> push_navigate(to: ~p"/lists/#{list.id}")}

      {:error, :invalid} ->
        {:noreply, assign(socket, invite: nil)}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-md py-10">
        <%= if @invite do %>
          <h1 class="text-xl font-semibold">You're invited</h1>
          <p class="mt-2">
            {inviter(@invite)} wants to share <strong>{@invite.list.name}</strong>
            with you ({if @invite.role == :view, do: "view only", else: "can edit"}).
          </p>
          <button id="accept-invite" phx-click="accept" class="btn btn-primary mt-4">
            Add it to my lists
          </button>
        <% else %>
          <h1 class="text-xl font-semibold">This invite isn't valid</h1>
          <p class="mt-2 opacity-80">
            It may have been used already, cancelled, or be more than 30 days old. Ask for a
            new one.
          </p>
          <.link navigate={~p"/"} class="btn mt-4">Go to my lists</.link>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  defp inviter(%{invited_by: %User{} = user}), do: User.display_name(user)
  defp inviter(_invite), do: "Someone"
end
