defmodule FantastodoWeb.TodoComponents do
  @moduledoc """
  Building blocks for list pages: status bubbles, due date chips and the
  list tree in the sidebar.
  """
  use FantastodoWeb, :html

  alias Fantastodo.Todos.Item

  @status_labels %{todo: "Todo", in_progress: "In progress", blocked: "Blocked", done: "Done"}

  def status_label(status), do: Map.fetch!(@status_labels, status)

  def priority_label(priority), do: "P#{priority}"

  @doc """
  The round status bubble. `next` is the status a click moves to.
  See the `StatusBubble` hook.
  """
  attr :item, Item, required: true
  attr :next, :atom, required: true

  def status_bubble(assigns) do
    ~H"""
    <button
      type="button"
      id={"bubble-#{@item.id}"}
      phx-hook="StatusBubble"
      data-bubble
      data-item-id={@item.id}
      data-status={@item.status}
      data-next-status={@next}
      data-priority={@item.priority}
      class="status-bubble"
      title={"#{status_label(@item.status)}. Click: #{status_label(@next)}. Right-click or long press for more."}
      aria-label={"Status: #{status_label(@item.status)}"}
    ></button>
    """
  end

  @doc "Small menu for picking any status. Rendered next to a bubble."
  attr :item, Item, required: true

  def status_picker(assigns) do
    ~H"""
    <div
      id={"status-picker-#{@item.id}"}
      class="absolute left-0 top-7 z-30 w-40 rounded-box border border-base-300 bg-base-100 p-1 shadow-lg"
      phx-click-away="close_status_picker"
      phx-window-keydown="close_status_picker"
      phx-key="Escape"
    >
      <button
        :for={status <- Item.statuses()}
        type="button"
        phx-click="set_status"
        phx-value-id={@item.id}
        phx-value-status={status}
        class={[
          "flex w-full items-center gap-2 rounded px-2 py-1.5 text-left text-sm hover:bg-base-200",
          status == @item.status && "font-semibold"
        ]}
      >
        <span
          class="status-bubble pointer-events-none"
          data-status={status}
          data-priority={@item.priority}
        />
        {status_label(status)}
      </button>
    </div>
    """
  end

  @doc "Due date chip: red when overdue, green for today."
  attr :item, Item, required: true
  attr :today, Date, required: true

  def due_chip(assigns) do
    ~H"""
    <span
      :if={@item.due_date}
      class={[
        "inline-flex items-center gap-1 text-xs",
        due_class(@item, @today)
      ]}
    >
      <.icon name="hero-calendar-micro" class="size-3.5" />
      {due_label(@item.due_date, @item.due_time, @today)}
      <.icon :if={@item.todoist_recurrence} name="hero-arrow-path-micro" class="size-3.5" />
    </span>
    """
  end

  defp due_class(%Item{status: :done}, _today), do: "opacity-60"

  defp due_class(%Item{due_date: date}, today) do
    case Date.compare(date, today) do
      :lt -> "text-error"
      :eq -> "text-success"
      :gt -> "opacity-70"
    end
  end

  @doc "Human due date: Today, Tomorrow, a weekday within a week, else the date."
  def due_label(date, time, today) do
    day =
      case Date.diff(date, today) do
        0 -> "Today"
        1 -> "Tomorrow"
        -1 -> "Yesterday"
        n when n > 1 and n < 7 -> Calendar.strftime(date, "%A")
        _ when date.year == today.year -> Calendar.strftime(date, "%b %-d")
        _ -> Calendar.strftime(date, "%b %-d, %Y")
      end

    if time, do: "#{day} #{format_time(time)}", else: day
  end

  def format_time(%Time{} = time) do
    time |> Calendar.strftime("%-I:%M%P") |> String.replace(":00", "")
  end

  @doc """
  The sidebar: Inbox first, then the list tree. Siblings can be reordered by
  dragging (the `Sortable` hook pushes `move_list`); nesting is changed in
  the list's settings.
  """
  attr :tree, :list, required: true
  attr :counts, :map, required: true
  attr :current_id, :string, default: nil

  def sidebar(assigns) do
    {inbox, rest} = Enum.split_with(assigns.tree, & &1.list.inbox)
    assigns = assign(assigns, inbox: inbox, rest: rest)

    ~H"""
    <nav class="p-2 text-sm">
      <.list_link
        :for={%{list: list} <- @inbox}
        list={list}
        count={Map.get(@counts, list.id, 0)}
        current_id={@current_id}
        icon="hero-inbox"
      />

      <div class="mt-4 mb-1 flex items-center justify-between px-2">
        <span class="text-xs font-semibold uppercase tracking-wide opacity-60">Lists</span>
        <button
          type="button"
          phx-click="new_list"
          class="rounded p-0.5 opacity-60 hover:bg-base-300 hover:opacity-100"
          title="New list"
        >
          <.icon name="hero-plus-micro" class="size-4" />
        </button>
      </div>

      <.tree_level nodes={@rest} counts={@counts} current_id={@current_id} />
    </nav>
    """
  end

  attr :nodes, :list, required: true
  attr :parent_id, :any, default: nil
  attr :counts, :map, required: true
  attr :current_id, :string, default: nil

  defp tree_level(assigns) do
    ~H"""
    <div
      id={"tree-#{@parent_id || "root"}"}
      phx-hook="Sortable"
      data-group={"lists-#{@parent_id || "root"}"}
      data-event="move_list"
      data-parent-id={@parent_id}
      class={[@parent_id && "ml-3 border-l border-base-300 pl-1"]}
    >
      <div :for={node <- @nodes} id={"tree-node-#{node.list.id}"} data-id={node.list.id}>
        <.list_link
          list={node.list}
          count={Map.get(@counts, node.list.id, 0)}
          current_id={@current_id}
          has_children={node.children != []}
        />
        <.tree_level
          :if={node.children != [] and not node.list.collapsed}
          nodes={node.children}
          parent_id={node.list.id}
          counts={@counts}
          current_id={@current_id}
        />
      </div>
    </div>
    """
  end

  attr :list, :map, required: true
  attr :count, :integer, required: true
  attr :current_id, :string, default: nil
  attr :has_children, :boolean, default: false
  attr :icon, :string, default: nil

  defp list_link(assigns) do
    ~H"""
    <div class={[
      "group flex items-center gap-1 rounded px-1 py-1",
      @list.id == @current_id && "bg-base-300 font-medium",
      @list.id != @current_id && "hover:bg-base-200"
    ]}>
      <button
        :if={@has_children}
        type="button"
        phx-click="toggle_list_collapsed"
        phx-value-id={@list.id}
        class="rounded p-0.5 opacity-50 hover:opacity-100"
        aria-label="Expand or collapse"
      >
        <.icon
          name={if @list.collapsed, do: "hero-chevron-right-micro", else: "hero-chevron-down-micro"}
          class="size-3.5"
        />
      </button>
      <span :if={!@has_children} class="w-4.5" />
      <.link patch={~p"/lists/#{@list.id}"} class="flex flex-1 min-w-0 items-center gap-2">
        <.icon :if={@icon} name={@icon} class="size-4 opacity-70" />
        <.icon
          :if={!@icon && @list.kind == :notes}
          name="hero-document-text"
          class="size-4 opacity-50"
        />
        <.icon
          :if={!@icon && @list.kind == :checklist}
          name="hero-clipboard-document-check"
          class="size-4 opacity-50"
        />
        <.icon
          :if={!@icon && @list.kind == :shopping}
          name="hero-shopping-cart"
          class="size-4 opacity-50"
        />
        <span class="truncate">{@list.name}</span>
      </.link>
      <span :if={@count > 0 and @list.kind != :notes} class="text-xs tabular-nums opacity-50">
        {@count}
      </span>
    </div>
    """
  end
end
