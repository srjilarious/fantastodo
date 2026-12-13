defmodule FantastodoWeb.PreferencesLive do
  @moduledoc """
  Everyday settings: display name, timezone and what a click on a status
  bubble does. Email and password live on the account page
  (`UserLive.Settings`), which needs a recent login. Lives in the
  `:require_authenticated_user` live_session.
  """
  use FantastodoWeb, :live_view

  alias Fantastodo.Accounts

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user

    {:ok,
     assign(socket,
       page_title: "Settings",
       form: to_form(Accounts.change_user_preferences(user)),
       timezones: Tzdata.zone_list()
     )}
  end

  @impl true
  def handle_event("save", %{"user" => params}, socket) do
    scope = socket.assigns.current_scope

    case Accounts.update_user_preferences(scope.user, params) do
      {:ok, user} ->
        {:noreply,
         socket
         |> assign(
           current_scope: %{scope | user: user},
           form: to_form(Accounts.change_user_preferences(user))
         )
         |> put_flash(:info, "Settings saved")}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        Settings
        <:subtitle>
          Signed in as {@current_scope.user.email}.
          <.link navigate={~p"/users/settings"} class="underline">Change email or password</.link>
        </:subtitle>
      </.header>

      <.form for={@form} id="preferences-form" phx-submit="save" class="space-y-4">
        <.input field={@form[:display_name]} label="Display name" autocomplete="off" />
        <.input
          field={@form[:timezone]}
          type="select"
          label="Timezone (due dates and reminders use it)"
          prompt="Choose a timezone"
          options={@timezones}
        />
        <.input
          field={@form[:status_cycle]}
          type="select"
          label="Clicking an item's status bubble"
          options={[
            {"Todo → Done", :todo_done},
            {"Todo → In progress → Done", :todo_progress_done}
          ]}
        />
        <p class="text-sm opacity-70">
          Right-click a bubble (or long press on a phone) to pick any status, including Blocked.
        </p>
        <.button variant="primary" phx-disable-with="Saving…">Save</.button>
      </.form>
    </Layouts.app>
    """
  end
end
