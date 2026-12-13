defmodule FantastodoWeb.ListLive do
  @moduledoc """
  The main page: the list tree in the sidebar, one list's sections and items
  in the middle, and an item drawer on the right.

  Routes (all in the `:require_authenticated_user` live_session):

    * `/` - the Inbox
    * `/lists/:id` - a list
    * `/lists/:id/items/:item_id` - a list with an item open in the drawer
  """
  use FantastodoWeb, :live_view

  import FantastodoWeb.TodoComponents

  alias Fantastodo.Accounts
  alias Fantastodo.Accounts.User
  alias Fantastodo.Todos
  alias Fantastodo.Todos.{Item, List}

  @impl true
  def mount(_params, _session, socket) do
    socket = maybe_set_timezone(socket)
    scope = socket.assigns.current_scope

    if connected?(socket), do: Todos.subscribe_lists(scope)

    {:ok,
     socket
     |> assign(
       list: nil,
       item: nil,
       show_done: false,
       status_picker: nil,
       editing_list: nil,
       new_list: nil,
       adding_section: nil,
       renaming_section: nil,
       adding_to_section: nil,
       editing_body: false,
       past_query: ""
     )
     |> assign_today()
     |> load_tree()}
  end

  # The browser sends its timezone when the socket connects. Use it until the
  # user picks one in settings.
  defp maybe_set_timezone(socket) do
    user = socket.assigns.current_scope.user
    tz = connected?(socket) && get_connect_params(socket)["timezone"]

    with nil <- user.timezone,
         tz when is_binary(tz) <- tz,
         {:ok, user} <- Accounts.update_user_preferences(user, %{timezone: tz}) do
      assign(socket, current_scope: %{socket.assigns.current_scope | user: user})
    else
      _ -> socket
    end
  end

  @impl true
  def handle_params(params, _url, socket) do
    scope = socket.assigns.current_scope

    case socket.assigns.live_action do
      :inbox ->
        {:noreply, socket |> show_list(Todos.get_or_create_inbox(scope)) |> close_drawer()}

      :show ->
        {:noreply, socket |> show_list(Todos.get_list!(scope, params["id"])) |> close_drawer()}

      :item ->
        item = Todos.get_item!(scope, params["item_id"])
        {:noreply, socket |> show_list(item.list) |> open_drawer(item)}
    end
  end

  defp show_list(socket, %List{} = list) do
    previous = socket.assigns.list

    if previous && previous.id != list.id do
      Phoenix.PubSub.unsubscribe(Fantastodo.PubSub, "list:#{previous.id}")
    end

    if connected?(socket) and (previous == nil or previous.id != list.id) do
      Todos.subscribe_list(list.id)
    end

    socket =
      if previous && previous.id == list.id,
        do: socket,
        else:
          assign(socket, show_done: false, editing_list: nil, adding_section: nil, past_query: "")

    socket
    |> assign(list: list, page_title: list.name)
    |> load_contents()
  end

  defp open_drawer(socket, %Item{} = item) do
    same_item? = socket.assigns.item && socket.assigns.item.id == item.id

    socket
    |> assign(
      item: item,
      item_form: to_form(Todos.change_item(item)),
      events: Todos.item_events(socket.assigns.current_scope, item),
      editing_body: if(same_item?, do: socket.assigns.editing_body, else: item.body in [nil, ""])
    )
  end

  defp close_drawer(socket), do: assign(socket, item: nil, editing_body: false)

  defp load_tree(socket) do
    scope = socket.assigns.current_scope

    assign(socket,
      tree: Todos.list_tree(scope),
      counts: Todos.open_counts(scope)
    )
  end

  defp load_contents(socket) do
    contents = Todos.list_contents(socket.assigns.current_scope, socket.assigns.list)
    assign(socket, sections: contents.sections, items: contents.items)
  end

  defp assign_today(socket) do
    tz = User.timezone(socket.assigns.current_scope.user)
    assign(socket, today: tz |> DateTime.now!() |> DateTime.to_date())
  end

  ## PubSub

  @impl true
  def handle_info({:list_changed, list_id}, socket) do
    socket =
      if socket.assigns.list && socket.assigns.list.id == list_id do
        socket
        |> assign(list: Todos.get_list!(socket.assigns.current_scope, list_id))
        |> load_contents()
      else
        socket
      end

    {:noreply, refresh_drawer(socket)}
  rescue
    Ecto.NoResultsError ->
      {:noreply, push_navigate(socket, to: ~p"/")}
  end

  def handle_info(:lists_changed, socket) do
    {:noreply, load_tree(socket)}
  end

  defp refresh_drawer(%{assigns: %{item: nil}} = socket), do: socket

  defp refresh_drawer(socket) do
    item = Todos.get_item!(socket.assigns.current_scope, socket.assigns.item.id)
    open_drawer(socket, item)
  rescue
    Ecto.NoResultsError ->
      socket |> close_drawer() |> push_patch(to: ~p"/lists/#{socket.assigns.list.id}")
  end

  ## Lists

  @impl true
  def handle_event("new_list", _params, socket) do
    {:noreply, assign(socket, new_list: to_form(Todos.change_list(%List{})))}
  end

  def handle_event("cancel_new_list", _params, socket) do
    {:noreply, assign(socket, new_list: nil)}
  end

  def handle_event("create_list", %{"list" => params}, socket) do
    parent_id = blank_to_nil(params["parent_id"])

    case Todos.create_list(socket.assigns.current_scope, params, parent_id) do
      {:ok, list} ->
        {:noreply, socket |> assign(new_list: nil) |> push_patch(to: ~p"/lists/#{list.id}")}

      {:error, changeset} ->
        {:noreply, assign(socket, new_list: to_form(changeset))}
    end
  end

  def handle_event("toggle_list_collapsed", %{"id" => id}, socket) do
    Todos.toggle_list_collapsed(socket.assigns.current_scope, id)
    {:noreply, socket}
  end

  def handle_event("move_list", %{"id" => id} = params, socket) do
    scope = socket.assigns.current_scope
    list = Todos.get_list!(scope, id)
    Todos.move_list(scope, list, blank_to_nil(params["parent_id"]), params["before_id"])
    {:noreply, load_tree(socket)}
  end

  def handle_event("edit_list", _params, socket) do
    list = socket.assigns.list
    form = to_form(Todos.change_list(list), as: "list")
    {:noreply, assign(socket, editing_list: form)}
  end

  def handle_event("cancel_edit_list", _params, socket) do
    {:noreply, assign(socket, editing_list: nil)}
  end

  def handle_event("save_list", %{"list" => params}, socket) do
    scope = socket.assigns.current_scope
    list = socket.assigns.list

    case Todos.update_list(scope, list, params) do
      {:ok, updated} ->
        parent_id = blank_to_nil(params["parent_id"])

        socket =
          if not list.inbox and Map.has_key?(params, "parent_id") and parent_id != list.parent_id do
            case Todos.move_list(scope, updated, parent_id) do
              {:ok, _} -> socket
              {:error, _} -> put_flash(socket, :error, "A list can't be moved inside itself.")
            end
          else
            socket
          end

        {:noreply,
         socket
         |> assign(editing_list: nil, list: Todos.get_list!(scope, list.id))
         |> load_tree()}

      {:error, changeset} ->
        {:noreply, assign(socket, editing_list: to_form(changeset, as: "list"))}
    end
  end

  def handle_event("delete_list", _params, socket) do
    case Todos.delete_list(socket.assigns.current_scope, socket.assigns.list) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, "List deleted") |> push_patch(to: ~p"/")}

      {:error, :inbox} ->
        {:noreply, put_flash(socket, :error, "The Inbox can't be deleted.")}
    end
  end

  def handle_event("toggle_show_done", _params, socket) do
    {:noreply, assign(socket, show_done: !socket.assigns.show_done)}
  end

  def handle_event("reset_list", _params, socket) do
    {:ok, count} = Todos.reset_list(socket.assigns.current_scope, socket.assigns.list)

    {:noreply,
     put_flash(socket, :info, "Reset #{count} #{if count == 1, do: "item", else: "items"}")}
  end

  ## Sections

  def handle_event("add_section", _params, socket) do
    {:noreply, assign(socket, adding_section: to_form(%{"name" => ""}, as: "section"))}
  end

  def handle_event("cancel_add_section", _params, socket) do
    {:noreply, assign(socket, adding_section: nil)}
  end

  def handle_event("create_section", %{"section" => params}, socket) do
    case Todos.create_section(socket.assigns.current_scope, socket.assigns.list, params) do
      {:ok, _} -> {:noreply, socket |> assign(adding_section: nil) |> load_contents()}
      {:error, changeset} -> {:noreply, assign(socket, adding_section: to_form(changeset))}
    end
  end

  def handle_event("rename_section", %{"id" => id}, socket) do
    {:noreply, assign(socket, renaming_section: id)}
  end

  def handle_event("cancel_rename_section", _params, socket) do
    {:noreply, assign(socket, renaming_section: nil)}
  end

  def handle_event("save_section_name", %{"section_id" => id, "name" => name}, socket) do
    scope = socket.assigns.current_scope
    section = Todos.get_section!(scope, id)

    case Todos.update_section(scope, section, %{"name" => name}) do
      {:ok, _} -> {:noreply, socket |> assign(renaming_section: nil) |> load_contents()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "A section needs a name.")}
    end
  end

  def handle_event("delete_section", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    {:ok, _} = Todos.delete_section(scope, Todos.get_section!(scope, id))
    {:noreply, load_contents(socket)}
  end

  def handle_event("toggle_section_collapsed", %{"id" => id}, socket) do
    Todos.toggle_section_collapsed(socket.assigns.current_scope, id)
    {:noreply, socket}
  end

  def handle_event("move_section", %{"id" => id} = params, socket) do
    scope = socket.assigns.current_scope
    Todos.move_section(scope, Todos.get_section!(scope, id), params["before_id"])
    {:noreply, load_contents(socket)}
  end

  ## Items

  def handle_event("quick_add", %{"title" => title} = params, socket) do
    section_id = blank_to_nil(params["section_id"])

    case String.trim(title) do
      "" ->
        {:noreply, socket}

      text ->
        list = socket.assigns.list
        attrs = parse_quick_add(text, list.kind)
        scope = socket.assigns.current_scope

        result =
          if list.kind == :shopping,
            do: Todos.add_shopping_item(scope, list, attrs, section_id),
            else: Todos.create_item(scope, list, attrs, section_id)

        case result do
          {:ok, _item} ->
            {:noreply, socket |> load_contents() |> push_event("quick-add:clear", %{})}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, "Couldn't add that item.")}
        end
    end
  end

  def handle_event("add_to_section", %{"id" => id}, socket) do
    {:noreply, assign(socket, adding_to_section: id)}
  end

  def handle_event("cancel_add_to_section", _params, socket) do
    {:noreply, assign(socket, adding_to_section: nil)}
  end

  def handle_event("set_status", %{"id" => id, "status" => status}, socket) do
    scope = socket.assigns.current_scope
    item = Todos.get_item!(scope, id)
    {:ok, _} = Todos.set_status(scope, item, String.to_existing_atom(status))
    {:noreply, socket |> assign(status_picker: nil) |> load_contents() |> refresh_drawer()}
  end

  def handle_event("set_quantity", %{"id" => id, "quantity" => quantity}, socket) do
    scope = socket.assigns.current_scope
    item = Todos.get_item!(scope, id)
    quantity = quantity |> to_string() |> String.to_integer() |> max(1) |> min(999)
    {:ok, _} = Todos.update_item(scope, item, %{"quantity" => quantity})
    {:noreply, socket |> load_contents() |> refresh_drawer()}
  end

  def handle_event("add_back", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    {:ok, _} = Todos.add_back(scope, Todos.get_item!(scope, id))
    {:noreply, socket |> load_contents() |> refresh_drawer()}
  end

  def handle_event("search_past", %{"q" => query}, socket) do
    {:noreply, assign(socket, past_query: query)}
  end

  def handle_event("open_status_picker", %{"id" => id}, socket) do
    {:noreply, assign(socket, status_picker: id)}
  end

  def handle_event("close_status_picker", _params, socket) do
    {:noreply, assign(socket, status_picker: nil)}
  end

  def handle_event("move_item", %{"id" => id} = params, socket) do
    scope = socket.assigns.current_scope
    item = Todos.get_item!(scope, id)
    list_id = blank_to_nil(params["list_id"]) || socket.assigns.list.id
    Todos.move_item(scope, item, list_id, blank_to_nil(params["section_id"]), params["before_id"])
    {:noreply, load_contents(socket)}
  end

  def handle_event("open_item", %{"id" => id}, socket) do
    {:noreply, push_patch(socket, to: ~p"/lists/#{socket.assigns.list.id}/items/#{id}")}
  end

  def handle_event("close_item", _params, socket) do
    if socket.assigns.item do
      {:noreply, push_patch(socket, to: ~p"/lists/#{socket.assigns.list.id}")}
    else
      {:noreply, socket}
    end
  end

  def handle_event("save_item", %{"item" => params}, socket) do
    case Todos.update_item(socket.assigns.current_scope, socket.assigns.item, params) do
      {:ok, item} ->
        {:noreply, socket |> open_drawer(item) |> load_contents()}

      {:error, changeset} ->
        {:noreply, assign(socket, item_form: to_form(Map.put(changeset, :action, :validate)))}
    end
  end

  def handle_event("toggle_body_edit", _params, socket) do
    {:noreply, assign(socket, editing_body: !socket.assigns.editing_body)}
  end

  def handle_event("relocate_item", %{"list_id" => list_id} = params, socket) do
    scope = socket.assigns.current_scope
    item = socket.assigns.item
    # A new list starts with no section; the section select only applies within the same list.
    section_id = if list_id == item.list_id, do: blank_to_nil(params["section_id"])
    {:ok, item} = Todos.move_item(scope, item, list_id, section_id)
    {:noreply, push_patch(socket, to: ~p"/lists/#{item.list_id}/items/#{item.id}")}
  end

  def handle_event("delete_item", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    {:ok, _} = Todos.delete_item(scope, Todos.get_item!(scope, id))

    socket = load_contents(socket)

    if socket.assigns.item && socket.assigns.item.id == id do
      {:noreply, socket |> close_drawer() |> push_patch(to: ~p"/lists/#{socket.assigns.list.id}")}
    else
      {:noreply, socket}
    end
  end

  ## Helpers

  @priority_flag ~r/^p([1-4])$/i
  @quantity_flag ~r/^(?:[x×](\d{1,3})|(\d{1,3})[x×])$/iu

  @doc """
  Reads a quick-add line. A "p1".."p4" word sets the priority. In shopping
  lists, "x3" or "3x" sets the quantity. Those words are removed from the
  title (unless nothing else is left).
  """
  def parse_quick_add(text, kind \\ :tasks) do
    flag? = fn word ->
      Regex.match?(@priority_flag, word) or
        (kind == :shopping and Regex.match?(@quantity_flag, word))
    end

    {flags, words} = text |> String.split() |> Enum.split_with(flag?)
    title = if words == [], do: String.trim(text), else: Enum.join(words, " ")

    Enum.reduce(flags, %{"title" => title}, fn word, attrs ->
      case Regex.run(@priority_flag, word) do
        [_, priority] ->
          Map.put(attrs, "priority", String.to_integer(priority))

        nil ->
          [_ | groups] = Regex.run(@quantity_flag, word)
          quantity = groups |> Enum.reject(&(&1 == "")) |> hd() |> String.to_integer()
          Map.put(attrs, "quantity", max(quantity, 1))
      end
    end)
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp visible_items(items, %List{kind: :shopping}, _show_done),
    do: Enum.reject(items, &(&1.status == :done))

  defp visible_items(items, list, show_done) do
    if list.kind == :notes or show_done,
      do: items,
      else: Enum.reject(items, &(&1.status == :done))
  end

  defp quick_add_placeholder(%List{kind: :shopping} = list),
    do: "Add to #{list.name}… (q)  tip: \"Milk x3\" sets the quantity"

  defp quick_add_placeholder(%List{kind: :notes} = list), do: "Add a note to #{list.name}… (q)"
  defp quick_add_placeholder(list), do: "Add to #{list.name}… (q)  tip: \"p1\" sets priority"

  defp drawer_statuses(%List{kind: kind}) when kind in [:shopping, :checklist], do: [:todo, :done]
  defp drawer_statuses(_list), do: Item.statuses()

  defp list_kind_options do
    [{"Tasks", :tasks}, {"Shopping", :shopping}, {"Checklist", :checklist}, {"Notes", :notes}]
  end

  # Done items across all sections, most often added first, filtered by the
  # search box.
  defp past_items(items_by_section, query) do
    query = query |> String.trim() |> String.downcase()

    items_by_section
    |> Map.values()
    |> Elixir.List.flatten()
    |> Enum.filter(&(&1.status == :done))
    |> Enum.filter(&(query == "" or String.contains?(String.downcase(&1.title), query)))
    |> Todos.sort_past_items()
  end

  defp done_count(items_by_section) do
    items_by_section |> Map.values() |> Elixir.List.flatten() |> Enum.count(&(&1.status == :done))
  end

  # Flattened tree for selects: [{"  Name", id}], indented by depth.
  defp list_options(tree, exclude_ids \\ []) do
    flatten_tree(tree, 0, exclude_ids)
  end

  defp flatten_tree(nodes, depth, exclude_ids) do
    Enum.flat_map(nodes, fn %{list: list, children: children} ->
      if list.id in exclude_ids do
        []
      else
        [
          {String.duplicate("  ", depth) <> list.name, list.id}
          | flatten_tree(children, depth + 1, exclude_ids)
        ]
      end
    end)
  end

  ## Render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <:sidebar>
        <.sidebar tree={@tree} counts={@counts} current_id={@list && @list.id} />
      </:sidebar>

      <div id="list-page" phx-hook="Shortcuts" class="flex min-h-full">
        <div class="flex-1 min-w-0 px-4 py-6 sm:px-8">
          <div class="mx-auto max-w-3xl">
            <.new_list_panel :if={@new_list} form={@new_list} tree={@tree} />

            <.list_header
              list={@list}
              show_done={@show_done}
              done_count={done_count(@items)}
            />

            <.edit_list_panel
              :if={@editing_list}
              form={@editing_list}
              list={@list}
              parent_options={
                list_options(
                  Enum.reject(@tree, & &1.list.inbox),
                  [@list.id | Todos.descendant_ids(@current_scope, @list.id)]
                )
              }
            />

            <form
              id="quick-add"
              phx-submit="quick_add"
              phx-hook=".QuickAdd"
              class="mt-4 flex items-center gap-2 rounded-box border border-base-300 bg-base-100 px-3 py-2 focus-within:border-primary"
            >
              <.icon name="hero-plus" class="size-5 opacity-50" />
              <input
                id="quick-add-input"
                name="title"
                type="text"
                autocomplete="off"
                placeholder={quick_add_placeholder(@list)}
                class="flex-1 bg-transparent outline-none text-sm py-1"
              />
            </form>
            <script :type={Phoenix.LiveView.ColocatedHook} name=".QuickAdd">
              export default {
                mounted() {
                  this.handleEvent("quick-add:clear", () => {
                    this.el.querySelectorAll("input[name=title]").forEach(i => i.value = "")
                  })
                }
              }
            </script>

            <.item_group
              id="group-none"
              list={@list}
              section={nil}
              items={visible_items(Map.get(@items, nil, []), @list, @show_done)}
              today={@today}
              scope={@current_scope}
              status_picker={@status_picker}
              selected_id={@item && @item.id}
            />

            <div
              id="sections"
              phx-hook="Sortable"
              data-group="sections"
              data-event="move_section"
              data-handle=".section-handle"
            >
              <section
                :for={section <- @sections}
                id={"section-#{section.id}"}
                data-id={section.id}
                class="mt-6"
              >
                <.section_header
                  section={section}
                  count={Enum.count(Map.get(@items, section.id, []), &(&1.status != :done))}
                  renaming={@renaming_section == section.id}
                />
                <div :if={!section.collapsed}>
                  <.item_group
                    id={"group-#{section.id}"}
                    list={@list}
                    section={section}
                    items={visible_items(Map.get(@items, section.id, []), @list, @show_done)}
                    today={@today}
                    scope={@current_scope}
                    status_picker={@status_picker}
                    selected_id={@item && @item.id}
                  />
                  <form
                    :if={@adding_to_section == section.id}
                    id={"add-to-#{section.id}"}
                    phx-submit="quick_add"
                    phx-hook=".QuickAdd"
                    class="ml-8 mt-1 flex items-center gap-2"
                  >
                    <input type="hidden" name="section_id" value={section.id} />
                    <input
                      name="title"
                      type="text"
                      autocomplete="off"
                      phx-mounted={JS.focus()}
                      phx-keydown="cancel_add_to_section"
                      phx-key="Escape"
                      placeholder="Item name"
                      class="input input-sm flex-1"
                    />
                    <button
                      type="button"
                      phx-click="cancel_add_to_section"
                      class="btn btn-sm btn-ghost"
                    >Done</button>
                  </form>
                  <button
                    :if={@adding_to_section != section.id}
                    type="button"
                    phx-click="add_to_section"
                    phx-value-id={section.id}
                    class="ml-8 mt-1 flex items-center gap-1 text-sm opacity-50 hover:opacity-100"
                  >
                    <.icon name="hero-plus-micro" class="size-4" /> Add item
                  </button>
                </div>
              </section>
            </div>

            <div class="mt-6">
              <form
                :if={@adding_section}
                id="add-section"
                phx-submit="create_section"
                class="flex items-center gap-2"
              >
                <input
                  name="section[name]"
                  type="text"
                  autocomplete="off"
                  phx-mounted={JS.focus()}
                  placeholder="Section name"
                  class="input input-sm flex-1"
                />
                <button class="btn btn-sm btn-primary">Add section</button>
                <button type="button" phx-click="cancel_add_section" class="btn btn-sm btn-ghost">Cancel</button>
              </form>
              <button
                :if={!@adding_section}
                type="button"
                phx-click="add_section"
                class="flex items-center gap-1 text-sm opacity-50 hover:opacity-100"
              >
                <.icon name="hero-plus-micro" class="size-4" /> Add section
              </button>
            </div>

            <.past_items
              :if={@list.kind == :shopping}
              items={past_items(@items, @past_query)}
              total={done_count(@items)}
              query={@past_query}
            />

            <.shortcut_help />
          </div>
        </div>

        <.item_drawer
          :if={@item}
          item={@item}
          form={@item_form}
          events={@events}
          today={@today}
          scope={@current_scope}
          editing_body={@editing_body}
          list_options={list_options(@tree)}
          sections={@sections}
        />
      </div>
    </Layouts.app>
    """
  end

  attr :list, List, required: true
  attr :show_done, :boolean, required: true
  attr :done_count, :integer, required: true

  defp list_header(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-2">
      <h1 class="text-2xl font-semibold tracking-tight">{@list.name}</h1>
      <span :if={@list.kind != :tasks} class="badge badge-ghost badge-sm">{@list.kind}</span>
      <div class="flex-1" />
      <button
        :if={@list.kind not in [:notes, :shopping] and @done_count > 0}
        type="button"
        phx-click="toggle_show_done"
        class="btn btn-ghost btn-sm"
      >
        <.icon name={if @show_done, do: "hero-eye-slash", else: "hero-eye"} class="size-4" />
        {if @show_done, do: "Hide", else: "Show"} done ({@done_count})
      </button>
      <button
        :if={@list.kind == :checklist and @done_count > 0}
        type="button"
        phx-click="reset_list"
        class="btn btn-ghost btn-sm"
      >
        <.icon name="hero-arrow-uturn-left" class="size-4" /> Reset
      </button>
      <button type="button" phx-click="edit_list" class="btn btn-ghost btn-sm" title="List settings">
        <.icon name="hero-cog-6-tooth" class="size-4" />
      </button>
    </div>
    """
  end

  attr :form, :any, required: true
  attr :tree, :list, required: true

  defp new_list_panel(assigns) do
    ~H"""
    <div class="mb-6 rounded-box border border-base-300 bg-base-200/50 p-4">
      <h2 class="mb-2 font-semibold">New list</h2>
      <.form for={@form} id="new-list-form" phx-submit="create_list" class="space-y-2">
        <.input field={@form[:name]} label="Name" phx-mounted={JS.focus()} autocomplete="off" />
        <div class="grid grid-cols-2 gap-3">
          <.input
            field={@form[:kind]}
            type="select"
            label="Kind"
            options={list_kind_options()}
          />
          <.input
            name="list[parent_id]"
            value=""
            type="select"
            label="Inside"
            options={[{"(top level)", ""} | list_options(Enum.reject(@tree, & &1.list.inbox))]}
          />
        </div>
        <div class="flex gap-2">
          <.button variant="primary">Create</.button>
          <button type="button" phx-click="cancel_new_list" class="btn btn-ghost">Cancel</button>
        </div>
      </.form>
    </div>
    """
  end

  attr :form, :any, required: true
  attr :list, List, required: true
  attr :parent_options, :list, required: true

  defp edit_list_panel(assigns) do
    ~H"""
    <div class="mt-4 rounded-box border border-base-300 bg-base-200/50 p-4">
      <.form for={@form} id="edit-list-form" phx-submit="save_list" class="space-y-2">
        <.input field={@form[:name]} label="Name" autocomplete="off" />
        <div class="grid grid-cols-2 gap-3">
          <.input
            field={@form[:kind]}
            type="select"
            label="Kind"
            options={list_kind_options()}
          />
          <.input
            :if={!@list.inbox}
            name="list[parent_id]"
            value={@list.parent_id || ""}
            type="select"
            label="Inside"
            options={[{"(top level)", ""} | @parent_options]}
          />
        </div>
        <div class="flex items-center gap-2">
          <.button variant="primary">Save</.button>
          <button type="button" phx-click="cancel_edit_list" class="btn btn-ghost">Cancel</button>
          <div class="flex-1" />
          <button
            :if={!@list.inbox}
            type="button"
            phx-click="delete_list"
            data-confirm={"Delete \"#{@list.name}\" with all its sub-lists, sections and items?"}
            class="btn btn-ghost text-error"
          >
            Delete list
          </button>
        </div>
      </.form>
    </div>
    """
  end

  attr :section, :any, required: true
  attr :count, :integer, required: true
  attr :renaming, :boolean, required: true

  defp section_header(assigns) do
    ~H"""
    <div class="group flex items-center gap-2 border-b border-base-300 pb-1">
      <span
        class="section-handle cursor-grab opacity-0 group-hover:opacity-40"
        title="Drag to reorder"
      >
        <.icon name="hero-bars-2-micro" class="size-4" />
      </span>
      <button
        type="button"
        phx-click="toggle_section_collapsed"
        phx-value-id={@section.id}
        class="opacity-50 hover:opacity-100"
      >
        <.icon
          name={
            if @section.collapsed, do: "hero-chevron-right-micro", else: "hero-chevron-down-micro"
          }
          class="size-4"
        />
      </button>
      <%= if @renaming do %>
        <form phx-submit="save_section_name" class="flex flex-1 items-center gap-2">
          <input type="hidden" name="section_id" value={@section.id} />
          <input
            name="name"
            value={@section.name}
            phx-mounted={JS.focus()}
            phx-keydown="cancel_rename_section"
            phx-key="Escape"
            class="input input-sm flex-1"
          />
          <button class="btn btn-sm btn-primary">Save</button>
        </form>
      <% else %>
        <h2 class="font-semibold">{@section.name}</h2>
        <span :if={@count > 0} class="text-xs opacity-50">{@count}</span>
        <div class="flex-1" />
        <div class="flex gap-1 opacity-0 group-hover:opacity-100 focus-within:opacity-100">
          <button
            type="button"
            phx-click="rename_section"
            phx-value-id={@section.id}
            class="rounded p-1 hover:bg-base-200"
            title="Rename"
          >
            <.icon name="hero-pencil-micro" class="size-4" />
          </button>
          <button
            type="button"
            phx-click="delete_section"
            phx-value-id={@section.id}
            data-confirm={"Delete section \"#{@section.name}\" and its items?"}
            class="rounded p-1 hover:bg-base-200 text-error"
            title="Delete"
          >
            <.icon name="hero-trash-micro" class="size-4" />
          </button>
        </div>
      <% end %>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :list, List, required: true
  attr :section, :any, required: true
  attr :items, :list, required: true
  attr :today, Date, required: true
  attr :scope, :any, required: true
  attr :status_picker, :string, default: nil
  attr :selected_id, :string, default: nil

  defp item_group(assigns) do
    ~H"""
    <ul
      id={@id}
      phx-hook="Sortable"
      data-group={"items-#{@list.id}"}
      data-event="move_item"
      data-list-id={@list.id}
      data-section-id={@section && @section.id}
      class="mt-2 min-h-2"
    >
      <li
        :for={item <- @items}
        id={"item-#{item.id}"}
        data-id={item.id}
        data-row
        class={[
          "item-row group relative flex items-start gap-3 rounded px-2 py-2 border-b border-base-200",
          item.id == @selected_id && "bg-base-200"
        ]}
      >
        <%= if @list.kind != :notes do %>
          <div class="relative">
            <.status_bubble item={item} next={Todos.next_status(@scope, item, @list)} />
            <%= if @status_picker == item.id do %>
              <.quantity_picker :if={@list.kind == :shopping} item={item} />
              <.status_picker :if={@list.kind != :shopping} item={item} />
            <% end %>
          </div>
        <% else %>
          <.icon name="hero-document-text" class="size-5 opacity-40 mt-0.5" />
        <% end %>
        <button
          type="button"
          phx-click="open_item"
          phx-value-id={item.id}
          class="flex-1 min-w-0 text-left cursor-pointer"
        >
          <div class="item-title text-sm break-words">
            {item.title}
            <span
              :if={@list.kind == :shopping and item.quantity > 1}
              class="ml-1 rounded bg-base-300 px-1.5 py-0.5 text-xs font-semibold tabular-nums"
            >
              ×{item.quantity}
            </span>
          </div>
          <div
            :if={@list.kind == :notes and item.body not in [nil, ""]}
            class="text-xs opacity-60 truncate"
          >
            {item.body |> String.split("\n", parts: 2) |> hd()}
          </div>
          <div
            :if={
              item.due_date || item.labels != [] || item.status in [:in_progress, :blocked] ||
                (item.body not in [nil, ""] and @list.kind != :notes)
            }
            class="mt-0.5 flex flex-wrap items-center gap-x-3 gap-y-0.5"
          >
            <.due_chip item={item} today={@today} />
            <.icon
              :if={item.body not in [nil, ""] and @list.kind != :notes}
              name="hero-bars-3-bottom-left-micro"
              class="size-3.5 opacity-50"
            />
            <span :for={label <- item.labels} class="text-xs opacity-60">@{label}</span>
            <span :if={item.status in [:in_progress, :blocked]} class="text-xs opacity-60">
              {status_label(item.status)}
            </span>
          </div>
        </button>
      </li>
    </ul>
    """
  end

  attr :items, :list, required: true
  attr :total, :integer, required: true
  attr :query, :string, required: true

  # Checked-off shopping items, ready to add back with one tap.
  defp past_items(assigns) do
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

  # Right-click / long press on a shopping item: pick how many.
  defp quantity_picker(assigns) do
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

  attr :item, Item, required: true
  attr :form, :any, required: true
  attr :events, :list, required: true
  attr :today, Date, required: true
  attr :scope, :any, required: true
  attr :editing_body, :boolean, required: true
  attr :list_options, :list, required: true
  attr :sections, :list, required: true

  defp item_drawer(assigns) do
    ~H"""
    <aside
      id="item-drawer"
      class="fixed inset-0 z-40 overflow-y-auto bg-base-100 sm:static sm:inset-auto sm:z-auto sm:w-[28rem] sm:shrink-0 sm:border-l sm:border-base-300"
    >
      <div class="sticky top-0 z-10 flex items-center gap-2 border-b border-base-300 bg-base-100 px-4 py-2">
        <span class="text-xs opacity-60">{@item.list.name}{@item.section && " / #{@item.section.name}"}</span>
        <div class="flex-1" />
        <button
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

          <div :if={@item.list.kind not in [:notes, :shopping]} class="grid grid-cols-2 gap-3">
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

          <div :if={@item.todoist_recurrence} class="flex items-center gap-2 text-xs opacity-70">
            <.icon name="hero-arrow-path-micro" class="size-4" />
            Repeats "{@item.todoist_recurrence}" (from Todoist; repeating comes in M2)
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
        </.form>

        <form id={"relocate-#{@item.id}"} phx-change="relocate_item" class="grid grid-cols-2 gap-3">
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

  defp shortcut_help(assigns) do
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
        <dt><kbd class="kbd kbd-sm">Esc</kbd></dt>
        <dd>Close the item / leave a field</dd>
        <dt><kbd class="kbd kbd-sm">?</kbd></dt>
        <dd>Show or hide this help</dd>
      </dl>
    </div>
    """
  end

  defp format_time_input(%Time{} = time), do: Calendar.strftime(time, "%H:%M")
  defp format_time_input(value) when is_binary(value), do: String.slice(value, 0, 5)

  defp format_event_time(datetime, scope) do
    datetime
    |> DateTime.shift_zone!(User.timezone(scope.user))
    |> Calendar.strftime("%b %-d %-I:%M%P")
  end

  defp describe_event(%{kind: :created}), do: "Created"
  defp describe_event(%{kind: :imported}), do: "Imported from Todoist"
  defp describe_event(%{kind: :moved}), do: "Moved"

  defp describe_event(%{kind: :readded, data: %{"quantity" => q}}) when q > 1,
    do: "Added back (×#{q})"

  defp describe_event(%{kind: :readded}), do: "Added back"

  defp describe_event(%{kind: :status, data: %{"to" => to}}) do
    "Marked #{to |> String.to_existing_atom() |> status_label() |> String.downcase()}"
  end

  defp describe_event(%{kind: :edited, data: %{"fields" => fields}}) do
    "Edited " <> Enum.map_join(fields, ", ", &String.replace(&1, "_", " "))
  end

  defp describe_event(%{kind: kind}), do: to_string(kind)
end
