defmodule FantastodoWeb.PreferencesLive do
  @moduledoc """
  Everyday settings: display name, timezone, what a click on a status
  bubble does, automatic reminders, and browser notifications (the
  `PushSetup` hook). Email and password live on the account page
  (`UserLive.Settings`), which needs a recent login. Lives in the
  `:require_authenticated_user` live_session.
  """
  use FantastodoWeb, :live_view

  alias Fantastodo.{Accounts, Push}
  alias Fantastodo.Push.WebPush

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user

    {:ok,
     assign(socket,
       page_title: "Settings",
       form: to_form(Accounts.change_user_preferences(user)),
       timezones: Tzdata.zone_list(),
       push_enabled: WebPush.enabled?(),
       vapid_key: WebPush.public_key(),
       push_state: "checking",
       browser_count: length(Push.list_browser_subscriptions(socket.assigns.current_scope))
     )}
  end

  @impl true
  def handle_event("push_state", %{"state" => state}, socket) do
    {:noreply, assign(socket, push_state: state)}
  end

  def handle_event("push_subscribed", params, socket) do
    case Push.subscribe_browser(socket.assigns.current_scope, params) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(push_state: "subscribed")
         |> assign_browser_count()
         |> put_flash(:info, "Notifications are on for this browser.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "The browser sent a subscription we couldn't use.")}
    end
  end

  def handle_event("push_unsubscribed", %{"endpoint" => endpoint}, socket) do
    Push.unsubscribe_browser(socket.assigns.current_scope, endpoint)

    {:noreply,
     socket
     |> assign(push_state: "off")
     |> assign_browser_count()
     |> put_flash(:info, "Notifications are off for this browser.")}
  end

  def handle_event("push_test", _params, socket) do
    sent =
      Push.notify(socket.assigns.current_scope.user.id, %{
        "title" => "Fantastodo test",
        "body" => "Notifications work.",
        "url" => "/settings",
        "tag" => "test"
      })

    {:noreply,
     put_flash(
       socket,
       :info,
       "Sent a test to #{sent} #{if sent == 1, do: "browser", else: "browsers"}."
     )}
  end

  def handle_event("push_error", %{"message" => message}, socket) do
    {:noreply, put_flash(socket, :error, "Couldn't turn on notifications: #{message}")}
  end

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

  defp assign_browser_count(socket) do
    assign(socket,
      browser_count: length(Push.list_browser_subscriptions(socket.assigns.current_scope))
    )
  end

  defp reminder_options do
    [
      {"Off", ""},
      {"At the due time", 0},
      {"5 minutes before", 5},
      {"10 minutes before", 10},
      {"15 minutes before", 15},
      {"30 minutes before", 30},
      {"1 hour before", 60}
    ]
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
        <.input
          field={@form[:auto_reminder_minutes]}
          type="select"
          label="Automatic reminder when an item gets a due time"
          options={reminder_options()}
        />
        <.button variant="primary" phx-disable-with="Saving…">Save</.button>
      </.form>

      <section
        id="push-setup"
        phx-hook="PushSetup"
        data-vapid-key={@vapid_key}
        class="mt-10 rounded-box border border-base-300 p-4"
      >
        <h2 class="font-semibold">Browser notifications</h2>
        <p class="mt-1 text-sm opacity-70">
          Reminders arrive as notifications in each browser you turn them on in
          ({@browser_count} so far). The Android app gets them separately.
        </p>
        <%= cond do %>
          <% !@push_enabled -> %>
            <p class="mt-3 text-sm text-warning">
              This server has no VAPID keys, so browser push is off. See docs/self-hosting.md.
            </p>
          <% @push_state == "unsupported" -> %>
            <p class="mt-3 text-sm opacity-70">
              This browser doesn't support push notifications. On iPhone, add Fantastodo to
              the home screen first.
            </p>
          <% @push_state == "denied" -> %>
            <p class="mt-3 text-sm text-warning">
              Notifications are blocked for this site. Allow them in the browser's site
              settings, then reload.
            </p>
          <% @push_state == "subscribed" -> %>
            <div class="mt-3 flex gap-2">
              <button id="push-test" data-push-action="test" class="btn btn-sm">Send a test</button>
              <button id="push-disable" data-push-action="disable" class="btn btn-sm btn-ghost">
                Turn off for this browser
              </button>
            </div>
          <% true -> %>
            <button id="push-enable" data-push-action="enable" class="btn btn-sm btn-primary mt-3">
              Turn on for this browser
            </button>
        <% end %>
      </section>
    </Layouts.app>
    """
  end
end
