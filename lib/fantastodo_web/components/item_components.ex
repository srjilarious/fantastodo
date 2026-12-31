defmodule FantastodoWeb.ItemComponents do
  @moduledoc """
  Item rows, the item drawer and the shopping-list pickers, shared by the
  list page and the Today/Upcoming/Search views in `FantastodoWeb.ListLive`.

  The components only render; every `phx-click` here is handled by
  `ListLive`.
  """
  use FantastodoWeb, :html

  import FantastodoWeb.TodoComponents

  alias Fantastodo.Accounts.User
  alias Fantastodo.Recurrence
  alias Fantastodo.Todos
  alias Fantastodo.Todos.{Item, List}

  @doc """
  A column of item rows.

  With `sortable`, rows can be dragged (the `Sortable` hook pushes
  `move_item` with the group's list and section). In the Today and Upcoming
  views rows come from many lists: leave `list` nil and set `show_list` to
  print each row's list name.
  """
  attr :id, :string, required: true
  attr :items, :list, required: true
  attr :list, List, default: nil
  attr :section, :any, default: nil
  attr :sortable, :boolean, default: false
  attr :show_list, :boolean, default: false
  attr :today, Date, required: true
  attr :scope, :any, required: true
  attr :status_picker, :string, default: nil
  attr :selected_id, :string, default: nil
  attr :members, :map, default: %{}
  attr :can_edit, :boolean, default: true

  def item_rows(assigns) do
    ~H"""
    <ul
      id={@id}
      phx-hook={@sortable && "Sortable"}
      data-group={@sortable && "items-#{@list.id}"}
      data-event={@sortable && "move_item"}
      data-list-id={@sortable && @list.id}
      data-section-id={@sortable && @section && @section.id}
      class="mt-2 min-h-2"
    >
      <.item_row
        :for={item <- @items}
        item={item}
        list={@list || item.list}
        show_list={@show_list}
        today={@today}
        scope={@scope}
        status_picker={@status_picker}
        selected={item.id == @selected_id}
        assignee={@members[item.assignee_id]}
        can_edit={@can_edit}
      />
    </ul>
    """
  end

  attr :item, Item, required: true
  attr :list, List, required: true
  attr :show_list, :boolean, default: false
  attr :today, Date, required: true
  attr :scope, :any, required: true
  attr :status_picker, :string, default: nil
  attr :selected, :boolean, default: false
  attr :assignee, :any, default: nil
  attr :can_edit, :boolean, default: true

  defp item_row(assigns) do
    ~H"""
    <li
      id={"item-#{@item.id}"}
      data-id={@item.id}
      data-row
      class={[
        "item-row group relative flex items-start gap-3 rounded px-2 py-2 border-b border-base-200",
        @selected && "bg-base-200"
      ]}
    >
      <%= if @list.kind != :notes do %>
        <div class="relative">
          <.status_bubble
            item={@item}
            next={Todos.next_status(@scope, @item, @list)}
            disabled={!@can_edit}
          />
          <%= if @status_picker == @item.id do %>
            <.quantity_picker :if={@list.kind == :shopping} item={@item} />
            <.status_picker :if={@list.kind != :shopping} item={@item} />
          <% end %>
        </div>
      <% else %>
        <.icon name="hero-document-text" class="size-5 opacity-40 mt-0.5" />
      <% end %>
      <button
        type="button"
        phx-click="open_item"
        phx-value-id={@item.id}
        class="flex-1 min-w-0 text-left cursor-pointer"
      >
        <div class="item-title text-sm break-words">
          {@item.title}
          <span
            :if={@list.kind == :shopping and @item.quantity > 1}
            class="ml-1 rounded bg-base-300 px-1.5 py-0.5 text-xs font-semibold tabular-nums"
          >
            ×{@item.quantity}
          </span>
          <span
            :if={@item.ai_sort == :pending}
            id={"ai-sort-#{@item.id}"}
            class="ml-1 inline-flex items-center gap-0.5 text-xs text-primary animate-pulse"
            title="Waiting for AI sorting"
          >
            <.icon name="hero-sparkles-micro" class="size-3.5" /> sorting
          </span>
          <span
            :if={@item.ai_sort == :failed}
            id={"ai-sort-#{@item.id}"}
            class="ml-1 inline-flex items-center gap-0.5 text-xs text-error"
            title="AI sorting failed; open the item for the reason"
          >
            <.icon name="hero-sparkles-micro" class="size-3.5" /> sort failed
          </span>
        </div>
        <div
          :if={@list.kind == :notes and @item.body not in [nil, ""]}
          class="text-xs opacity-60 truncate"
        >
          {@item.body |> String.split("\n", parts: 2) |> hd()}
        </div>
        <div
          :if={
            @show_list || @item.due_date || @item.labels != [] || @assignee ||
              @item.status in [:in_progress, :blocked] ||
              (@item.body not in [nil, ""] and @list.kind != :notes)
          }
          class="mt-0.5 flex flex-wrap items-center gap-x-3 gap-y-0.5"
        >
          <.due_chip item={@item} today={@today} />
          <.icon
            :if={@item.body not in [nil, ""] and @list.kind != :notes}
            name="hero-bars-3-bottom-left-micro"
            class="size-3.5 opacity-50"
          />
          <span :for={label <- @item.labels} class="text-xs opacity-60">@{label}</span>
          <span :if={@item.status in [:in_progress, :blocked]} class="text-xs opacity-60">
            {status_label(@item.status)}
          </span>
          <span :if={@assignee} class="text-xs opacity-60" title="Assigned to">
            <.icon name="hero-user-micro" class="size-3.5" /> {@assignee}
          </span>
          <span :if={@show_list} class="ml-auto text-xs opacity-50">
            {@list.name}{@item.section && " / #{@item.section.name}"}
          </span>
        </div>
      </button>
    </li>
    """
  end

  attr :items, :list, required: true
  attr :total, :integer, required: true
  attr :query, :string, required: true

  @doc "Checked-off shopping items, ready to add back with one tap."
  def past_items(assigns) do
    ~H"""
    <section :if={@total > 0} id="past-items" class="mt-10">
      <div class="flex items-center gap-3 border-b border-base-300 pb-1">
        <h2 class="font-semibold">Past items</h2>
        <span class="text-xs opacity-50">{@total}</span>
        <div class="flex-1" />
        <form id="past-search" phx-change="search_past" phx-submit="search_past" class="w-48">
          <input
            type="search"
            name="q"
            value={@query}
            phx-debounce="150"
            autocomplete="off"
            placeholder="Find an item"
            class="input input-sm w-full"
          />
        </form>
      </div>
      <ul class="mt-1">
        <li
          :for={item <- @items}
          id={"past-#{item.id}"}
          class="group flex items-center gap-3 rounded px-2 py-1.5 hover:bg-base-200"
        >
          <button
            type="button"
            phx-click="add_back"
            phx-value-id={item.id}
            class="flex size-6 items-center justify-center rounded-full border border-base-300 hover:border-primary hover:bg-primary hover:text-primary-content"
            title="Add back to the list"
          >
            <.icon name="hero-plus-micro" class="size-4" />
          </button>
          <button
            type="button"
            phx-click="add_back"
            phx-value-id={item.id}
            class="flex-1 min-w-0 truncate text-left text-sm opacity-80"
          >
            {item.title}
          </button>
          <span class="text-xs tabular-nums opacity-40" title="Times added to the list">
            {item.times_added}×
          </span>
          <button
            type="button"
            phx-click="open_item"
            phx-value-id={item.id}
            class="rounded p-1 opacity-0 hover:bg-base-300 group-hover:opacity-60"
            title="Details"
          >
            <.icon name="hero-ellipsis-horizontal-micro" class="size-4" />
          </button>
        </li>
        <li :if={@items == []} class="px-2 py-2 text-sm opacity-50">No past items match.</li>
      </ul>
    </section>
    """
  end

  attr :item, Item, required: true

  @doc "Right-click / long press on a shopping item: pick how many."
  def quantity_picker(assigns) do
    ~H"""
    <div
      id={"quantity-picker-#{@item.id}"}
      class="absolute left-0 top-7 z-30 w-56 rounded-box border border-base-300 bg-base-100 p-2 shadow-lg"
      phx-click-away="close_status_picker"
      phx-window-keydown="close_status_picker"
      phx-key="Escape"
    >
      <div class="mb-1 text-xs opacity-60">Quantity</div>
      <div class="flex items-center gap-1">
        <button
          type="button"
          phx-click="set_quantity"
          phx-value-id={@item.id}
          phx-value-quantity={max(@item.quantity - 1, 1)}
          class="btn btn-sm btn-ghost"
          aria-label="One fewer"
        >
          <.icon name="hero-minus-micro" class="size-4" />
        </button>
        <span class="w-8 text-center font-semibold tabular-nums">{@item.quantity}</span>
        <button
          type="button"
          phx-click="set_quantity"
          phx-value-id={@item.id}
          phx-value-quantity={@item.quantity + 1}
          class="btn btn-sm btn-ghost"
          aria-label="One more"
        >
          <.icon name="hero-plus-micro" class="size-4" />
        </button>
      </div>
      <div class="mt-1 flex flex-wrap gap-1">
        <button
          :for={n <- [1, 2, 3, 4, 6, 12]}
          type="button"
          phx-click="set_quantity"
          phx-value-id={@item.id}
          phx-value-quantity={n}
          class={[
            "btn btn-xs",
            n == @item.quantity && "btn-primary",
            n != @item.quantity && "btn-ghost"
          ]}
        >
          {n}
        </button>
      </div>
    </div>
    """
  end

  @reminder_presets [
    {"At the due time", 0},
    {"5 minutes before", 5},
    {"15 minutes before", 15},
    {"30 minutes before", 30},
    {"1 hour before", 60},
    {"2 hours before", 120},
    {"1 day before", 1440}
  ]

  attr :item, Item, required: true
  attr :form, :any, required: true
  attr :events, :list, required: true
  attr :reminders, :list, required: true
  attr :today, Date, required: true
  attr :scope, :any, required: true
  attr :editing_body, :boolean, required: true
  attr :list_options, :list, required: true
  attr :sections, :list, required: true
  attr :repeat_error, :string, default: nil
  attr :can_edit, :boolean, default: true
  attr :member_options, :list, default: []
  attr :ai_enabled, :boolean, default: false

  @doc "The item editor on the right (full screen on phones)."
  def item_drawer(assigns) do
    assigns = assign(assigns, :reminder_presets, @reminder_presets)

    ~H"""
    <aside
      id="item-drawer"
      class="fixed inset-0 z-40 overflow-y-auto bg-base-100 sm:static sm:inset-auto sm:z-auto sm:w-[28rem] sm:shrink-0 sm:border-l sm:border-base-300"
    >
      <div class="sticky top-0 z-10 flex items-center gap-2 border-b border-base-300 bg-base-100 px-4 py-2">
        <.link
          patch={~p"/lists/#{@item.list_id}"}
          class="truncate text-xs opacity-60 hover:underline"
        >
          {@item.list.name}{@item.section && " / #{@item.section.name}"}
        </.link>
        <div class="flex-1" />
        <button
          :if={@can_edit and @ai_enabled}
          id="ai-sort-item"
          type="button"
          phx-click="ai_sort_item"
          phx-value-id={@item.id}
          disabled={@item.ai_sort == :pending}
          class="rounded p-1 hover:bg-base-200 text-primary disabled:opacity-40"
          title="AI sort: split and file this item"
        >
          <.icon name="hero-sparkles" class="size-4" />
        </button>
        <button
          :if={@can_edit}
          type="button"
          phx-click="delete_item"
          phx-value-id={@item.id}
          data-confirm="Delete this item?"
          class="rounded p-1 hover:bg-base-200 text-error"
          title="Delete"
        >
          <.icon name="hero-trash" class="size-4" />
        </button>
        <button
          type="button"
          phx-click="close_item"
          class="rounded p-1 hover:bg-base-200"
          title="Close (Esc)"
        >
          <.icon name="hero-x-mark" class="size-5" />
        </button>
      </div>

      <div class="space-y-4 p-4">
        <div :if={@item.list.kind != :notes} class="flex flex-wrap gap-1">
          <button
            :for={status <- drawer_statuses(@item.list)}
            type="button"
            phx-click="set_status"
            phx-value-id={@item.id}
            phx-value-status={status}
            disabled={!@can_edit}
            class={[
              "btn btn-xs",
              status == @item.status && "btn-primary",
              status != @item.status && "btn-ghost"
            ]}
          >
            {status_label(status)}
          </button>
        </div>

        <.form
          for={@form}
          id={"item-form-#{@item.id}"}
          phx-change="save_item"
          phx-submit="save_item"
          class="space-y-3"
        >
          <fieldset disabled={!@can_edit} class="space-y-3">
            <input
              type="text"
              name={@form[:title].name}
              value={@form[:title].value}
              phx-debounce="blur"
              class="w-full bg-transparent text-lg font-semibold outline-none border-b border-transparent focus:border-primary"
            />
            <p
              :for={msg <- Enum.map(@form[:title].errors, &translate_error/1)}
              class="text-sm text-error"
            >
              {msg}
            </p>

            <div :if={@item.list.kind == :shopping}>
              <label class="mb-1 block text-xs opacity-60">Quantity</label>
              <input
                type="number"
                min="1"
                max="999"
                name={@form[:quantity].name}
                value={@form[:quantity].value}
                phx-debounce="300"
                class="input input-sm w-28"
              />
              <span class="ml-2 text-xs opacity-60">
                Added {@item.times_added} {if @item.times_added == 1, do: "time", else: "times"}
              </span>
            </div>

            <div :if={@item.list.kind not in [:notes, :shopping]}>
              <div class="grid grid-cols-2 gap-3">
                <div>
                  <label class="mb-1 block text-xs opacity-60">Due date</label>
                  <input
                    type="date"
                    name={@form[:due_date].name}
                    value={@form[:due_date].value}
                    class="input input-sm w-full"
                  />
                </div>
                <div>
                  <label class="mb-1 block text-xs opacity-60">Time</label>
                  <input
                    type="time"
                    name={@form[:due_time].name}
                    value={@form[:due_time].value && format_time_input(@form[:due_time].value)}
                    disabled={@form[:due_date].value in [nil, ""]}
                    class="input input-sm w-full"
                  />
                </div>
              </div>
              <div class="mt-1 flex flex-wrap gap-1">
                <button
                  :for={
                    {label, value} <- [
                      {"Today", "today"},
                      {"Tomorrow", "tomorrow"},
                      {"Next week", "next week"}
                    ]
                  }
                  type="button"
                  phx-click="set_due"
                  phx-value-when={value}
                  class="btn btn-ghost btn-xs"
                >
                  {label}
                </button>
                <button
                  :if={@item.due_date}
                  type="button"
                  phx-click="set_due"
                  phx-value-when=""
                  class="btn btn-ghost btn-xs"
                >
                  No date
                </button>
              </div>
            </div>

            <div :if={@item.list.kind not in [:notes, :shopping]}>
              <label class="mb-1 block text-xs opacity-60">Priority</label>
              <div class="flex gap-1">
                <label
                  :for={p <- 1..4}
                  class={[
                    "btn btn-xs",
                    to_string(@form[:priority].value) == to_string(p) && "btn-active",
                    to_string(@form[:priority].value) != to_string(p) && "btn-ghost"
                  ]}
                >
                  <input
                    type="radio"
                    name={@form[:priority].name}
                    value={p}
                    checked={to_string(@form[:priority].value) == to_string(p)}
                    class="hidden"
                  />
                  <span
                    class="status-bubble pointer-events-none size-3!"
                    data-priority={p}
                    data-status="todo"
                  /> P{p}
                </label>
              </div>
            </div>

            <div>
              <div class="mb-1 flex items-center justify-between">
                <label class="text-xs opacity-60">Notes</label>
                <button
                  :if={@item.body not in [nil, ""]}
                  type="button"
                  phx-click="toggle_body_edit"
                  class="text-xs opacity-60 hover:opacity-100"
                >
                  {if @editing_body, do: "Preview", else: "Edit"}
                </button>
              </div>
              <textarea
                :if={@editing_body}
                name={@form[:body].name}
                phx-debounce="600"
                rows="8"
                placeholder="Markdown supported"
                class="textarea w-full text-sm"
              >{Phoenix.HTML.Form.normalize_value("textarea", @form[:body].value)}</textarea>
              <div
                :if={!@editing_body}
                phx-click="toggle_body_edit"
                class="markdown cursor-text rounded p-2 text-sm hover:bg-base-200"
              >
                {Phoenix.HTML.raw(Fantastodo.Markdown.to_html(@item.body))}
              </div>
            </div>
          </fieldset>
        </.form>

        <.repeat_editor
          :if={@item.list.kind not in [:notes, :shopping] and @can_edit}
          item={@item}
          error={@repeat_error}
        />

        <.reminder_editor
          :if={@item.list.kind != :notes}
          item={@item}
          reminders={@reminders}
          presets={@reminder_presets}
          scope={@scope}
        />

        <form
          :if={@member_options != [] and @item.list.kind != :notes}
          id={"assign-#{@item.id}"}
          phx-change="assign_item"
        >
          <label class="mb-1 block text-xs opacity-60">Assigned to</label>
          <select name="assignee_id" class="select select-sm w-full" disabled={!@can_edit}>
            {Phoenix.HTML.Form.options_for_select(
              [{"Nobody", ""} | @member_options],
              @item.assignee_id || ""
            )}
          </select>
        </form>

        <form
          :if={@can_edit}
          id={"relocate-#{@item.id}"}
          phx-change="relocate_item"
          class="grid grid-cols-2 gap-3"
        >
          <div>
            <label class="mb-1 block text-xs opacity-60">List</label>
            <select name="list_id" class="select select-sm w-full">
              {Phoenix.HTML.Form.options_for_select(@list_options, @item.list_id)}
            </select>
          </div>
          <div>
            <label class="mb-1 block text-xs opacity-60">Section</label>
            <select name="section_id" class="select select-sm w-full">
              {Phoenix.HTML.Form.options_for_select(
                [{"(none)", ""} | Enum.map(@sections, &{&1.name, &1.id})],
                @item.section_id || ""
              )}
            </select>
          </div>
        </form>

        <div :if={@item.labels != []} class="flex flex-wrap gap-1">
          <span :for={label <- @item.labels} class="badge badge-ghost badge-sm">@{label}</span>
        </div>

        <div>
          <h3 class="mb-1 text-xs font-semibold uppercase tracking-wide opacity-60">History</h3>
          <ul class="space-y-1 text-xs opacity-70">
            <li :for={event <- @events} class="flex gap-2">
              <span class="shrink-0 tabular-nums">{format_event_time(event.inserted_at, @scope)}</span>
              <span>{describe_event(event)}</span>
            </li>
          </ul>
        </div>
      </div>
    </aside>
    """
  end

  attr :item, Item, required: true
  attr :error, :string, default: nil

  # Shows the repeat rule and takes a new one as text ("every mon at 9am").
  defp repeat_editor(assigns) do
    ~H"""
    <div id={"repeat-#{@item.id}"}>
      <label class="mb-1 block text-xs opacity-60">Repeat</label>
      <div :if={@item.recurrence} class="mb-1 flex items-center gap-2 text-sm">
        <.icon name="hero-arrow-path-micro" class="size-4 opacity-70" />
        <span id={"repeat-description-#{@item.id}"}>{Recurrence.describe(@item.recurrence)}</span>
        <button
          type="button"
          phx-click="clear_recurrence"
          class="ml-auto text-xs opacity-60 hover:opacity-100"
        >
          Stop repeating
        </button>
      </div>
      <div
        :if={@item.todoist_recurrence && !@item.recurrence}
        class="mb-1 flex items-start gap-2 rounded bg-warning/15 px-2 py-1 text-xs"
      >
        <.icon name="hero-exclamation-triangle-micro" class="mt-0.5 size-4 shrink-0" />
        <span>
          Repeat needs review: Todoist said "{@item.todoist_recurrence}", which Fantastodo
          couldn't read. Type a repeat below.
        </span>
      </div>
      <form id={"repeat-form-#{@item.id}"} phx-submit="set_recurrence" class="flex gap-2">
        <input
          name="text"
          type="text"
          autocomplete="off"
          placeholder={
            if @item.recurrence,
              do: "Change: e.g. every other fri",
              else: "e.g. every mon, every 15th, every! 3 days"
          }
          class="input input-sm flex-1"
        />
        <button class="btn btn-sm">Set</button>
      </form>
      <p :if={@error} class="mt-1 text-xs text-error">{@error}</p>
    </div>
    """
  end

  attr :item, Item, required: true
  attr :reminders, :list, required: true
  attr :presets, :list, required: true
  attr :scope, :any, required: true

  defp reminder_editor(assigns) do
    ~H"""
    <div id={"reminders-#{@item.id}"}>
      <label class="mb-1 block text-xs opacity-60">Reminders</label>
      <ul :if={@reminders != []} class="mb-1 space-y-1">
        <li
          :for={reminder <- @reminders}
          id={"reminder-#{reminder.id}"}
          class="flex items-center gap-2 text-sm"
        >
          <.icon name="hero-bell-micro" class="size-4 opacity-60" />
          <span class={[reminder.sent_at && "opacity-50"]}>
            {describe_reminder(reminder, @scope)}
          </span>
          <button
            type="button"
            phx-click="delete_reminder"
            phx-value-id={reminder.id}
            class="ml-auto rounded p-0.5 opacity-50 hover:bg-base-200 hover:opacity-100"
            title="Remove reminder"
          >
            <.icon name="hero-x-mark-micro" class="size-4" />
          </button>
        </li>
      </ul>
      <form
        id={"reminder-form-#{@item.id}"}
        phx-submit="add_reminder"
        class="reminder-form flex flex-wrap gap-2"
      >
        <select :if={@item.due_date} name="offset" class="select select-sm flex-1">
          <option :for={{label, minutes} <- @presets} value={minutes}>{label}</option>
          <option value="custom">At a specific time…</option>
        </select>
        <input
          type="datetime-local"
          name="at"
          class={["reminder-at input input-sm flex-1", @item.due_date && "hidden"]}
        />
        <button class="btn btn-sm">Add</button>
      </form>
      <p :if={!@item.due_date} class="mt-1 text-xs opacity-60">
        Give the item a due date to remind relative to it.
      </p>
    </div>
    """
  end

  @doc "Keyboard shortcut help, toggled with ?."
  def shortcut_help(assigns) do
    ~H"""
    <div id="shortcut-help" class="hidden mt-8 rounded-box border border-base-300 p-4 text-sm">
      <h3 class="mb-2 font-semibold">Keyboard shortcuts</h3>
      <dl class="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1">
        <dt><kbd class="kbd kbd-sm">j</kbd> <kbd class="kbd kbd-sm">k</kbd></dt>
        <dd>Move down / up</dd>
        <dt><kbd class="kbd kbd-sm">x</kbd></dt>
        <dd>Toggle the selected item</dd>
        <dt><kbd class="kbd kbd-sm">Enter</kbd> <kbd class="kbd kbd-sm">e</kbd></dt>
        <dd>Open the selected item</dd>
        <dt><kbd class="kbd kbd-sm">q</kbd></dt>
        <dd>Quick add</dd>
        <dt><kbd class="kbd kbd-sm">/</kbd></dt>
        <dd>Search</dd>
        <dt>
          <kbd class="kbd kbd-sm">g</kbd> <kbd class="kbd kbd-sm">t</kbd>
          / <kbd class="kbd kbd-sm">u</kbd>
          / <kbd class="kbd kbd-sm">i</kbd>
        </dt>
        <dd>Go to Today / Upcoming / Inbox</dd>
        <dt><kbd class="kbd kbd-sm">Esc</kbd></dt>
        <dd>Close the item / leave a field</dd>
        <dt><kbd class="kbd kbd-sm">?</kbd></dt>
        <dd>Show or hide this help</dd>
      </dl>
    </div>
    """
  end

  ## Helpers

  def drawer_statuses(%List{kind: kind}) when kind in [:shopping, :checklist], do: [:todo, :done]
  def drawer_statuses(_list), do: Item.statuses()

  def describe_reminder(%{kind: :relative, offset_minutes: offset} = reminder, scope) do
    text =
      case offset do
        0 -> "At the due time"
        m when rem(m, 1440) == 0 -> plural(div(m, 1440), "day") <> " before"
        m when rem(m, 60) == 0 -> plural(div(m, 60), "hour") <> " before"
        m -> plural(m, "minute") <> " before"
      end

    if reminder.fire_at, do: "#{text} · #{format_local(reminder.fire_at, scope)}", else: text
  end

  def describe_reminder(%{kind: :absolute, at: at}, scope), do: format_local(at, scope)

  defp plural(1, unit), do: "1 #{unit}"
  defp plural(n, unit), do: "#{n} #{unit}s"

  defp format_local(datetime, scope) do
    datetime
    |> DateTime.shift_zone!(User.timezone(scope.user))
    |> Calendar.strftime("%a %b %-d, %-I:%M %p")
  end

  defp format_time_input(%Time{} = time), do: Calendar.strftime(time, "%H:%M")
  defp format_time_input(value) when is_binary(value), do: String.slice(value, 0, 5)

  defp format_event_time(datetime, scope) do
    datetime
    |> DateTime.shift_zone!(User.timezone(scope.user))
    |> Calendar.strftime("%b %-d %-I:%M%P")
  end

  def describe_event(%{kind: :created}), do: "Created"
  def describe_event(%{kind: :imported}), do: "Imported from Todoist"
  def describe_event(%{kind: :moved}), do: "Moved"

  def describe_event(%{kind: :readded, data: %{"quantity" => q}}) when q > 1,
    do: "Added back (×#{q})"

  def describe_event(%{kind: :readded}), do: "Added back"

  def describe_event(%{kind: :ai_sort, data: %{"state" => "failed"} = data}),
    do: "AI sort failed" <> if(data["reason"], do: ": #{data["reason"]}", else: "")

  def describe_event(%{kind: :ai_sort}), do: "Queued for AI sorting"

  def describe_event(%{kind: :completed, data: %{"next_due_date" => next}}) do
    "Completed; next due #{next |> Date.from_iso8601!() |> Calendar.strftime("%a %b %-d")}"
  end

  def describe_event(%{kind: :assigned, data: %{"assignee" => name}}) when is_binary(name),
    do: "Assigned to #{name}"

  def describe_event(%{kind: :assigned}), do: "Unassigned"

  def describe_event(%{kind: :status, data: %{"to" => to}}) do
    "Marked #{to |> String.to_existing_atom() |> status_label() |> String.downcase()}"
  end

  def describe_event(%{kind: :edited, data: %{"fields" => fields}}) do
    "Edited " <> Enum.map_join(fields, ", ", &String.replace(&1, "_", " "))
  end

  def describe_event(%{kind: kind}), do: to_string(kind)
end
