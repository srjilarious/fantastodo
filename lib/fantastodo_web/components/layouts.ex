defmodule FantastodoWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use FantastodoWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  slot :sidebar, doc: "when given, the page is full width with this sidebar on the left"
  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <div class="h-dvh flex flex-col">
      <header class="h-12 shrink-0 flex items-center gap-3 px-3 sm:px-4 border-b border-base-300 bg-base-100">
        <button
          :if={@sidebar != []}
          type="button"
          class="md:hidden p-1 rounded hover:bg-base-200"
          phx-click={JS.toggle_class("hidden", to: "#sidebar")}
          aria-label="Toggle lists"
        >
          <.icon name="hero-bars-3" class="size-5" />
        </button>
        <.link navigate={~p"/"} class="flex items-center gap-2 font-semibold tracking-tight">
          <span class="inline-flex size-6 items-center justify-center rounded-full bg-primary text-primary-content text-xs">
            <.icon name="hero-check-micro" class="size-4" />
          </span>
          Fantastodo
        </.link>
        <div class="flex-1" />
        <nav class="flex items-center gap-1 text-sm">
          <%= if @current_scope do %>
            <span class="hidden lg:inline px-2 text-xs opacity-60">{@current_scope.user.email}</span>
            <.link navigate={~p"/import"} class="px-2 py-1 rounded hover:bg-base-200 hidden sm:inline">
              Import
            </.link>
            <.link navigate={~p"/settings"} class="px-2 py-1 rounded hover:bg-base-200">
              Settings
            </.link>
            <.link
              href={~p"/users/log-out"}
              method="delete"
              class="px-2 py-1 rounded hover:bg-base-200"
            >
              Log out
            </.link>
          <% else %>
            <.link navigate={~p"/users/log-in"} class="px-2 py-1 rounded hover:bg-base-200">Log in</.link>
            <.link navigate={~p"/users/register"} class="px-2 py-1 rounded hover:bg-base-200">
              Register
            </.link>
          <% end %>
          <div class="ml-2"><.theme_toggle /></div>
        </nav>
      </header>

      <%= if @sidebar != [] do %>
        <div class="flex flex-1 min-h-0">
          <aside
            id="sidebar"
            class="hidden md:block w-64 shrink-0 overflow-y-auto border-r border-base-300 bg-base-200/40"
          >
            {render_slot(@sidebar)}
          </aside>
          <main class="flex-1 min-w-0 overflow-y-auto">
            {render_slot(@inner_block)}
          </main>
        </div>
      <% else %>
        <main class="flex-1 overflow-y-auto px-4 py-12 sm:px-6 lg:px-8">
          <div class="mx-auto max-w-2xl space-y-4">
            {render_slot(@inner_block)}
          </div>
        </main>
      <% end %>
    </div>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  The signed-in user's theme for a mode (`:light_theme` or `:dark_theme`),
  for the root layout's `<html>`; nil when signed out, so the browser's
  cached pair applies.
  """
  def theme_pick(assigns, field) do
    case assigns[:current_scope] do
      %{user: %{} = user} -> Map.get(user, field)
      _ -> nil
    end
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :themes, :list, required: true

  @doc """
  Radio cards with a tiny live preview of each theme: daisyUI themes apply
  to any element with data-theme.
  """
  def theme_picker(assigns) do
    ~H"""
    <fieldset>
      <legend class="mb-2 text-sm font-medium">{@label}</legend>
      <div class="grid grid-cols-2 gap-2 sm:grid-cols-3">
        <label :for={theme <- @themes} id={"#{@field.id}-#{theme.id}"} class="group cursor-pointer">
          <input
            type="radio"
            name={@field.name}
            value={theme.id}
            checked={to_string(@field.value) == theme.id}
            class="peer sr-only"
          />
          <div
            data-theme={theme.id}
            class="rounded-lg border-2 border-transparent bg-base-100 p-2 text-base-content ring-1 ring-base-300 transition peer-checked:border-primary peer-focus-visible:ring-2 group-hover:-translate-y-px"
          >
            <div class="flex items-center gap-1.5">
              <span class="size-3 rounded-full bg-primary"></span>
              <span class="size-3 rounded-full bg-secondary"></span>
              <span class="size-3 rounded-full bg-accent"></span>
              <span class="ml-auto h-2 w-6 rounded bg-base-300"></span>
            </div>
            <div class="mt-2 rounded bg-base-200 px-1.5 py-1 text-[11px] font-medium">
              {theme.name}
            </div>
          </div>
        </label>
      </div>
    </fieldset>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme-mode=light]_&]:left-1/3 [[data-theme-mode=dark]_&]:left-2/3 [[data-theme-source=system]_&]:!left-0 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
