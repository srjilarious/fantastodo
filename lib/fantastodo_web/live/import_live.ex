defmodule FantastodoWeb.ImportLive do
  @moduledoc """
  Imports active projects, sections and tasks from Todoist. The API token is
  only held for the one request; it is never stored. Lives in the
  `:require_authenticated_user` live_session.
  """
  use FantastodoWeb, :live_view

  alias Fantastodo.Todos.TodoistImport

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Import",
       form: to_form(%{"token" => ""}, as: "import"),
       running: false,
       progress: [],
       result: nil,
       error: nil
     )}
  end

  @impl true
  def handle_event("import", %{"import" => %{"token" => token}}, socket) do
    token = String.trim(token)

    if token == "" do
      {:noreply, assign(socket, error: "Paste your Todoist API token first.")}
    else
      scope = socket.assigns.current_scope
      live_view = self()
      progress = fn message -> send(live_view, {:progress, message}) end

      socket =
        socket
        |> assign(running: true, progress: ["Fetching from Todoist…"], result: nil, error: nil)
        |> assign(form: to_form(%{"token" => ""}, as: "import"))
        |> start_async(:import, fn ->
          with {:ok, data} <- TodoistImport.fetch(token) do
            progress.(
              "Got #{length(data["projects"] || [])} projects, #{length(data["sections"] || [])} sections, #{length(data["items"] || [])} tasks"
            )

            TodoistImport.import_data(scope, data, progress)
          end
        end)

      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:progress, message}, socket) do
    {:noreply, assign(socket, progress: socket.assigns.progress ++ [message])}
  end

  @impl true
  def handle_async(:import, {:ok, {:ok, counts}}, socket) do
    {:noreply, assign(socket, running: false, result: counts)}
  end

  def handle_async(:import, {:ok, {:error, message}}, socket) when is_binary(message) do
    {:noreply, assign(socket, running: false, error: message)}
  end

  def handle_async(:import, {:ok, {:error, reason}}, socket) do
    {:noreply, assign(socket, running: false, error: "Import failed: #{inspect(reason)}")}
  end

  def handle_async(:import, {:exit, reason}, socket) do
    {:noreply,
     assign(socket,
       running: false,
       error: "Import crashed: #{inspect(reason)}. Nothing was saved."
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        Import from Todoist
        <:subtitle>
          Brings in your active projects (as lists), sections and tasks. Run it again
          any time; anything already imported is skipped.
        </:subtitle>
      </.header>

      <ol class="list-decimal space-y-1 pl-5 text-sm opacity-80">
        <li>
          In Todoist, open <strong>Settings &gt; Integrations &gt; Developer</strong>
          and copy your API token.
        </li>
        <li>Paste it below. It's used for this one request and never stored.</li>
        <li>Keep this page open until the import finishes.</li>
      </ol>

      <.form for={@form} id="import-form" phx-submit="import" class="space-y-3">
        <.input
          field={@form[:token]}
          type="password"
          label="Todoist API token"
          autocomplete="off"
          disabled={@running}
        />
        <.button variant="primary" phx-disable-with="Importing…" disabled={@running}>
          Import
        </.button>
      </.form>

      <div :if={@progress != []} class="rounded-box border border-base-300 p-4 text-sm">
        <p :for={line <- @progress} class="flex items-center gap-2">
          <.icon name="hero-check-micro" class="size-4 opacity-60" /> {line}
        </p>
        <p :if={@running} class="flex items-center gap-2 opacity-70">
          <.icon name="hero-arrow-path-micro" class="size-4 motion-safe:animate-spin" /> Working…
        </p>
      </div>

      <div :if={@result} class="rounded-box border border-success/40 bg-success/10 p-4 text-sm">
        <p class="font-semibold">Import finished</p>
        <p>
          {@result.lists} lists, {@result.sections} sections, {@result.items} items and {@result.reminders} reminders added.
          <span :if={@result.skipped > 0}>{@result.skipped} already imported.</span>
        </p>
        <p :if={@result.unconverted_repeats > 0} class="mt-1 opacity-80">
          {@result.unconverted_repeats} repeating {if @result.unconverted_repeats == 1,
            do: "task has a repeat",
            else: "tasks have repeats"} Fantastodo couldn't read. Search for them by opening
          the items marked "Repeat needs review" and set the repeat by hand.
        </p>
        <.link navigate={~p"/"} class="mt-2 inline-block underline">Go to your lists</.link>
      </div>

      <div :if={@error} class="rounded-box border border-error/40 bg-error/10 p-4 text-sm text-error">
        {@error}
      </div>
    </Layouts.app>
    """
  end
end
