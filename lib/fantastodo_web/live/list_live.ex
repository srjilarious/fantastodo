defmodule FantastodoWeb.ListLive do
  @moduledoc """
  The main page: the list tree in the sidebar, the middle pane, and an item
  drawer on the right.

  The middle pane shows one of:

    * a list (`/` for the Inbox, `/lists/:id`, `/lists/:id/items/:item_id`
      with an item open)
    * Today (`/today`): overdue and due today
    * Upcoming (`/upcoming`): the next two weeks by day
    * Search results (`/search?q=...`)
    * Assigned to me (`/assigned`)

  In the views an open item is `?item=<id>`. All routes are in the
  `:require_authenticated_user` live_session.
  """
  use FantastodoWeb, :live_view

  import FantastodoWeb.TodoComponents
  import FantastodoWeb.ItemComponents

  alias Fantastodo.{Accounts, Ai, DateText, QuickAdd, Reminders, Sharing, Todos}
  alias Fantastodo.Accounts.User
  alias Fantastodo.Todos.{Item, List}

  @views [:today, :upcoming, :search, :assigned]
  @upcoming_days 14

  @impl true
  def mount(_params, _session, socket) do
    socket = maybe_set_timezone(socket)
    scope = socket.assigns.current_scope

    if connected?(socket), do: Todos.subscribe_lists(scope)

    {:ok,
     socket
     |> assign(
       view: :list,
       list: nil,
       role: :owner,
       members: %{},
       item: nil,
       show_done: false,
       status_picker: nil,
       editing_list: nil,
       new_list: nil,
       sharing: nil,
       adding_section: nil,
       renaming_section: nil,
       adding_to_section: nil,
       editing_body: false,
       repeat_error: nil,
       past_query: "",
       search_query: "",
       agenda: nil,
       sections: [],
       items: %{},
       ai_enabled: Ai.enabled?(scope)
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

      view when view in @views ->
        socket = show_view(socket, view, params)

        socket =
          case params["item"] do
            nil -> close_drawer(socket)
            id -> open_drawer(socket, Todos.get_item!(scope, id))
          end

        {:noreply, socket}
    end
  end

  defp show_list(socket, %List{} = list) do
    previous = socket.assigns.list
    scope = socket.assigns.current_scope

    if previous && previous.id != list.id, do: unsubscribe_list(previous)

    if connected?(socket) and (previous == nil or previous.id != list.id) do
      Todos.subscribe_list(list.id)
    end

    socket =
      if previous && previous.id == list.id,
        do: socket,
        else:
          assign(socket,
            show_done: false,
            editing_list: nil,
            sharing: nil,
            adding_section: nil,
            past_query: ""
          )

    socket
    |> assign(view: :list, list: list, page_title: list.name, agenda: nil)
    |> assign(role: Todos.role(scope, list))
    |> assign_members()
    |> load_contents()
  end

  defp unsubscribe_list(list),
    do: Phoenix.PubSub.unsubscribe(Fantastodo.PubSub, "list:#{list.id}")

  defp show_view(socket, view, params) do
    if socket.assigns.list, do: unsubscribe_list(socket.assigns.list)

    socket
    |> assign(
      view: view,
      list: nil,
      role: :owner,
      members: %{},
      editing_list: nil,
      sharing: nil,
      search_query: if(view == :search, do: params["q"] || "", else: ""),
      page_title: view_title(view)
    )
    |> load_agenda()
  end

  defp view_title(:today), do: "Today"
  defp view_title(:upcoming), do: "Upcoming"
  defp view_title(:search), do: "Search"
  defp view_title(:assigned), do: "Assigned to me"

  defp assign_members(socket) do
    members = Todos.list_members(socket.assigns.current_scope, socket.assigns.list)

    # Names only matter once a list has more than one person.
    names =
      if length(members) > 1,
        do: Map.new(members, &{&1.user.id, User.display_name(&1.user)}),
        else: %{}

    assign(socket, members: names)
  end

  defp open_drawer(socket, %Item{} = item) do
    scope = socket.assigns.current_scope
    same_item? = socket.assigns.item && socket.assigns.item.id == item.id

    sections =
      if socket.assigns.list && socket.assigns.list.id == item.list_id,
        do: socket.assigns.sections,
        else: Todos.list_contents(scope, item.list).sections

    members = Todos.list_members(scope, item.list)

    member_options =
      if length(members) > 1,
        do: Enum.map(members, &{User.display_name(&1.user), &1.user.id}),
        else: []

    assign(socket,
      item: item,
      item_form: to_form(Todos.change_item(item)),
      events: Todos.item_events(scope, item),
      reminders: Reminders.list_reminders(scope, item),
      drawer_sections: sections,
      drawer_can_edit: Todos.can_edit?(scope, item.list),
      member_options: member_options,
      repeat_error: if(same_item?, do: socket.assigns.repeat_error),
      editing_body: if(same_item?, do: socket.assigns.editing_body, else: item.body in [nil, ""])
    )
  end

  defp close_drawer(socket), do: assign(socket, item: nil, editing_body: false, repeat_error: nil)

  defp load_tree(socket) do
    scope = socket.assigns.current_scope
    today = socket.assigns.today

    assign(socket,
      tree: Todos.list_tree(scope),
      shared_tree: Todos.shared_tree(scope),
      counts: Todos.open_counts(scope),
      today_count: length(Todos.due_items(scope, nil, today)),
      show_assigned: Sharing.any_sharing?(scope)
    )
  end

  defp load_contents(socket) do
    contents = Todos.list_contents(socket.assigns.current_scope, socket.assigns.list)
    assign(socket, sections: contents.sections, items: contents.items)
  end

  defp load_agenda(socket) do
    scope = socket.assigns.current_scope
    today = socket.assigns.today

    agenda =
      case socket.assigns.view do
        :today ->
          items = Todos.due_items(scope, nil, today)

          {overdue, due_today} =
            Enum.split_with(items, &(Date.compare(&1.due_date, today) == :lt))

          %{overdue: overdue, today: due_today}

        :upcoming ->
          items = Todos.due_items(scope, nil, Date.add(today, @upcoming_days - 1))
          {overdue, rest} = Enum.split_with(items, &(Date.compare(&1.due_date, today) == :lt))
          by_date = Enum.group_by(rest, & &1.due_date)

          days =
            for offset <- 0..(@upcoming_days - 1),
                date = Date.add(today, offset),
                offset == 0 or Map.has_key?(by_date, date),
                do: {date, Map.get(by_date, date, [])}

          %{overdue: overdue, days: days}

        :search ->
          query = String.trim(socket.assigns.search_query)
          %{results: if(query == "", do: [], else: Todos.search_items(scope, query))}

        :assigned ->
          %{items: Todos.assigned_items(scope)}
      end

    assign(socket, agenda: agenda)
  end

  defp assign_today(socket) do
    assign(socket, today: User.today(socket.assigns.current_scope.user))
  end

  # Where the page is, and where an item opens, for the current view.
  defp base_path(%{assigns: %{view: :list, list: list}}), do: ~p"/lists/#{list.id}"
  defp base_path(%{assigns: %{view: :search, search_query: q}}), do: ~p"/search?#{[q: q]}"
  defp base_path(%{assigns: %{view: view}}), do: "/#{view}"

  defp item_path(%{assigns: %{view: :list, list: list}}, item_id),
    do: ~p"/lists/#{list.id}/items/#{item_id}"

  defp item_path(%{assigns: %{view: :search, search_query: q}}, item_id),
    do: ~p"/search?#{[q: q, item: item_id]}"

  defp item_path(%{assigns: %{view: view}}, item_id), do: "/#{view}?item=#{item_id}"

  # Reloads whatever the middle pane shows.
  defp reload(%{assigns: %{view: :list}} = socket), do: load_contents(socket)
  defp reload(socket), do: load_agenda(socket)

  ## PubSub

  @impl true
  def handle_info({:list_changed, list_id}, socket) do
    socket =
      if socket.assigns.list && socket.assigns.list.id == list_id do
        list = Todos.get_list!(socket.assigns.current_scope, list_id)

        socket
        |> assign(list: list, role: Todos.role(socket.assigns.current_scope, list))
        |> assign_members()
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
    socket = socket |> assign_today() |> load_tree()

    socket =
      if socket.assigns.view == :list,
        do: socket,
        else: socket |> load_agenda() |> refresh_drawer()

    {:noreply, socket}
  end

  # Anything else (e.g. test-mode emails sent from this process) is ignored.
  def handle_info(_message, socket), do: {:noreply, socket}

  defp refresh_drawer(%{assigns: %{item: nil}} = socket), do: socket

  defp refresh_drawer(socket) do
    item = Todos.get_item!(socket.assigns.current_scope, socket.assigns.item.id)
    open_drawer(socket, item)
  rescue
    Ecto.NoResultsError ->
      socket |> close_drawer() |> push_patch(to: base_path(socket))
  end

  ## Navigation

  @impl true
  def handle_event("go", %{"to" => to}, socket) do
    path =
      case to do
        "today" -> ~p"/today"
        "upcoming" -> ~p"/upcoming"
        _ -> ~p"/"
      end

    {:noreply, push_patch(socket, to: path)}
  end

  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, push_patch(socket, to: ~p"/search?#{[q: String.trim(q)]}")}
  end

  ## Lists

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
    {:noreply, assign(socket, editing_list: form, sharing: nil)}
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

  ## Sharing

  def handle_event("open_sharing", _params, socket) do
    {:noreply, socket |> assign(editing_list: nil) |> load_sharing()}
  end

  def handle_event("close_sharing", _params, socket) do
    {:noreply, assign(socket, sharing: nil)}
  end

  def handle_event("share_list", %{"email" => email, "role" => role}, socket) do
    scope = socket.assigns.current_scope
    role = if role == "view", do: :view, else: :edit

    url_fun = fn
      {:list, id} -> url(~p"/lists/#{id}")
      {:invite, token} -> url(~p"/invites/#{token}")
    end

    {kind, text} =
      case Sharing.share_list(scope, socket.assigns.list, email, role, url_fun) do
        {:ok, :shared} -> {:info, "Shared with #{email}."}
        {:ok, :invited} -> {:info, "Invite sent to #{email}."}
        {:error, :inbox} -> {:error, "The Inbox can't be shared."}
        {:error, :self} -> {:error, "That's you."}
        {:error, :invalid_email} -> {:error, "That doesn't look like an email address."}
        {:error, :already_shared} -> {:error, "Already shared with #{email}."}
      end

    {:noreply, socket |> put_flash(kind, text) |> load_sharing() |> assign_members()}
  end

  def handle_event("set_share_role", %{"share_id" => id, "role" => role}, socket) do
    role = if role == "view", do: :view, else: :edit
    {:ok, _} = Sharing.update_share_role(socket.assigns.current_scope, id, role)
    {:noreply, load_sharing(socket)}
  end

  def handle_event("remove_share", %{"id" => id}, socket) do
    :ok = Sharing.remove_share(socket.assigns.current_scope, id)
    {:noreply, socket |> load_sharing() |> assign_members()}
  end

  def handle_event("revoke_invite", %{"id" => id}, socket) do
    :ok = Sharing.revoke_invite(socket.assigns.current_scope, id)
    {:noreply, load_sharing(socket)}
  end

  def handle_event("leave_list", _params, socket) do
    :ok = Sharing.leave_list(socket.assigns.current_scope, socket.assigns.list)
    {:noreply, socket |> put_flash(:info, "You left the list.") |> push_navigate(to: ~p"/")}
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
    case String.trim(title) do
      "" ->
        {:noreply, socket}

      text ->
        if params["sort"] == "true",
          do: ai_capture(socket, text, blank_to_nil(params["section_id"])),
          else: quick_add(socket, text, blank_to_nil(params["section_id"]))
    end
  end

  def handle_event("ai_sort_item", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    case Ai.request_sort(scope, Todos.get_item!(scope, id)) do
      {:ok, _item} ->
        {:noreply, socket |> reload() |> put_flash(:info, "Sorting with AI…")}

      {:error, :not_configured} ->
        {:noreply, put_flash(socket, :error, "Set up AI sorting in Settings first.")}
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
    {:ok, updated} = Todos.set_status(scope, item, String.to_existing_atom(status))

    socket =
      if item.recurrence && status == "done" do
        next = due_label(updated.due_date, nil, socket.assigns.today)
        put_flash(socket, :info, "Done. Next: #{next}")
      else
        socket
      end

    {:noreply, socket |> assign(status_picker: nil) |> reload() |> refresh_drawer()}
  end

  def handle_event("set_quantity", %{"id" => id, "quantity" => quantity}, socket) do
    scope = socket.assigns.current_scope
    item = Todos.get_item!(scope, id)
    quantity = quantity |> to_string() |> String.to_integer() |> max(1) |> min(999)
    {:ok, _} = Todos.update_item(scope, item, %{"quantity" => quantity})
    {:noreply, socket |> reload() |> refresh_drawer()}
  end

  def handle_event("add_back", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    {:ok, _} = Todos.add_back(scope, Todos.get_item!(scope, id))
    {:noreply, socket |> reload() |> refresh_drawer()}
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
    {:noreply, push_patch(socket, to: item_path(socket, id))}
  end

  def handle_event("close_item", _params, socket) do
    if socket.assigns.item do
      {:noreply, push_patch(socket, to: base_path(socket))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("save_item", %{"item" => params}, socket) do
    case Todos.update_item(socket.assigns.current_scope, socket.assigns.item, params) do
      {:ok, _item} ->
        {:noreply, socket |> reload() |> refresh_drawer()}

      {:error, changeset} ->
        {:noreply, assign(socket, item_form: to_form(Map.put(changeset, :action, :validate)))}
    end
  end

  def handle_event("set_due", %{"when" => text}, socket) do
    due =
      case DateText.parse_date(text, socket.assigns.today) do
        {:ok, date} -> date
        :error -> nil
      end

    {:ok, _} =
      Todos.update_item(socket.assigns.current_scope, socket.assigns.item, %{"due_date" => due})

    {:noreply, socket |> reload() |> refresh_drawer()}
  end

  def handle_event("set_recurrence", %{"text" => text}, socket) do
    item = socket.assigns.item
    reference = item.due_date || socket.assigns.today

    case DateText.parse_recurrence(text, reference) do
      {:ok, rule, time} ->
        attrs = %{"recurrence" => rule}
        attrs = if time, do: Map.put(attrs, "due_time", time), else: attrs
        {:ok, _} = Todos.update_item(socket.assigns.current_scope, item, attrs)
        {:noreply, socket |> assign(repeat_error: nil) |> reload() |> refresh_drawer()}

      :error ->
        {:noreply,
         assign(socket,
           repeat_error:
             "Couldn't read \"#{text}\". Try \"every day\", \"every mon, thu\", \"every 15th\", \"every 2nd tue\" or \"every! 3 days\"."
         )}
    end
  end

  def handle_event("clear_recurrence", _params, socket) do
    {:ok, _} =
      Todos.update_item(socket.assigns.current_scope, socket.assigns.item, %{"recurrence" => nil})

    {:noreply, socket |> reload() |> refresh_drawer()}
  end

  def handle_event("add_reminder", params, socket) do
    scope = socket.assigns.current_scope
    item = socket.assigns.item

    attrs =
      case params do
        %{"offset" => offset} when offset not in ["custom", ""] ->
          %{"kind" => "relative", "offset_minutes" => offset}

        %{"at" => at} when at != "" ->
          %{"kind" => "absolute", "at" => local_to_utc(at, scope.user)}

        _ ->
          nil
      end

    case attrs && Reminders.create_reminder(scope, item, attrs) do
      {:ok, _} -> {:noreply, refresh_drawer(socket)}
      _ -> {:noreply, put_flash(socket, :error, "Pick when to be reminded.")}
    end
  end

  def handle_event("delete_reminder", %{"id" => id}, socket) do
    Reminders.delete_reminder(socket.assigns.current_scope, id)
    {:noreply, refresh_drawer(socket)}
  end

  def handle_event("assign_item", %{"assignee_id" => assignee_id}, socket) do
    scope = socket.assigns.current_scope
    {:ok, _} = Todos.assign_item(scope, socket.assigns.item, blank_to_nil(assignee_id))
    {:noreply, socket |> reload() |> refresh_drawer()}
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

    if socket.assigns.view == :list,
      do: {:noreply, push_patch(socket, to: ~p"/lists/#{item.list_id}/items/#{item.id}")},
      else: {:noreply, socket |> reload() |> refresh_drawer()}
  end

  def handle_event("delete_item", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    {:ok, _} = Todos.delete_item(scope, Todos.get_item!(scope, id))

    socket = reload(socket)

    if socket.assigns.item && socket.assigns.item.id == id do
      {:noreply, socket |> close_drawer() |> push_patch(to: base_path(socket))}
    else
      {:noreply, socket}
    end
  end

  ## Quick add

  # The wand button: the text goes in as said and an AI sort is queued. It
  # starts in the current list (the Inbox in agenda views), where items
  # stay if the model names no list.
  defp ai_capture(socket, text, section_id) do
    scope = socket.assigns.current_scope

    list =
      case socket.assigns.view do
        :list -> socket.assigns.list
        _ -> Todos.get_or_create_inbox(scope)
      end

    case Ai.capture(scope, text, list: list, section_id: section_id) do
      {:ok, _item, true} ->
        {:noreply,
         socket
         |> reload()
         |> push_event("quick-add:clear", %{})
         |> put_flash(:info, "Sorting with AI…")}

      {:ok, _item, false} ->
        {:noreply, socket |> reload() |> push_event("quick-add:clear", %{})}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Couldn't add that item.")}
    end
  end

  # Adds an item from the quick-add line. "#list" and "/section" pick where
  # it goes; otherwise it lands in the current list, or the Inbox in the
  # Today/Upcoming views (due today in Today, unless a date was typed).
  defp quick_add(socket, text, section_id) do
    scope = socket.assigns.current_scope
    today = socket.assigns.today

    default_list =
      case socket.assigns.view do
        :list -> socket.assigns.list
        _ -> Todos.get_or_create_inbox(scope)
      end

    options = [
      list: default_list,
      section_id: section_id,
      today: today,
      default_due: if(socket.assigns.view == :today, do: today)
    ]

    case QuickAdd.add(scope, text, options) do
      {:ok, item} ->
        socket =
          if item.list_id != default_list.id,
            do: put_flash(socket, :info, "Added to #{item.list.name}"),
            else: socket

        {:noreply, socket |> reload() |> push_event("quick-add:clear", %{})}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Couldn't add that item.")}
    end
  end

  ## Helpers

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  # A datetime-local value ("2026-12-20T09:30") in the user's zone, as UTC.
  defp local_to_utc(text, user) do
    with {:ok, naive} <- NaiveDateTime.from_iso8601(text <> ":00"),
         {:ok, local} <- DateTime.from_naive(naive, User.timezone(user)) do
      DateTime.shift_zone!(local, "Etc/UTC")
    else
      _ -> nil
    end
  end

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

  defp quick_add_placeholder(list),
    do: "Add to #{list.name}… (q)  e.g. \"Pay rent every 1st at 9am p1\""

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
          {String.duplicate("  ", depth) <> list.name, list.id}
          | flatten_tree(children, depth + 1, exclude_ids)
        ]
      end
    end)
  end

  # Lists an item can move to: your own, plus shared lists you can edit.
  defp move_options(tree, shared_tree, scope) do
    editable_shared = Enum.filter(shared_tree, &Todos.can_edit?(scope, &1.list))
    list_options(tree) ++ list_options(editable_shared)
  end

  defp day_heading(date, today) do
    case Date.diff(date, today) do
      0 -> "Today · " <> Calendar.strftime(date, "%a %b %-d")
      1 -> "Tomorrow · " <> Calendar.strftime(date, "%a %b %-d")
      _ -> Calendar.strftime(date, "%A · %b %-d")
    end
  end

  defp load_sharing(socket) do
    sharing = Sharing.list_sharing(socket.assigns.current_scope, socket.assigns.list)
    contacts = Sharing.contacts(socket.assigns.current_scope)
    assign(socket, sharing: Map.put(sharing, :contacts, contacts))
  end

  ## Render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <:sidebar>
        <.sidebar
          tree={@tree}
          shared={@shared_tree}
          counts={@counts}
          current_id={@list && @list.id}
          view={@view}
          today_count={@today_count}
          search={@search_query}
          show_assigned={@show_assigned}
        />
      </:sidebar>

      <div id="list-page" phx-hook="Shortcuts" class="flex min-h-full">
        <div class="flex-1 min-w-0 px-4 py-6 sm:px-8">
          <div class="mx-auto max-w-3xl">
            <.new_list_panel :if={@new_list} form={@new_list} tree={@tree} />

            <%= if @view == :list do %>
              <.list_pane {assigns} />
            <% else %>
              <.view_pane {assigns} />
            <% end %>

            <.shortcut_help />
          </div>
        </div>

        <.item_drawer
          :if={@item}
          item={@item}
          form={@item_form}
          events={@events}
          reminders={@reminders}
          today={@today}
          scope={@current_scope}
          editing_body={@editing_body}
          list_options={move_options(@tree, @shared_tree, @current_scope)}
          sections={@drawer_sections}
          repeat_error={@repeat_error}
          can_edit={@drawer_can_edit}
          member_options={@member_options}
          ai_enabled={@ai_enabled}
        />
      </div>
    </Layouts.app>
    """
  end

  defp list_pane(assigns) do
    assigns = assign(assigns, :can_edit, assigns.role in [:owner, :edit])

    ~H"""
    <.list_header
      list={@list}
      role={@role}
      show_done={@show_done}
      done_count={done_count(@items)}
      member_count={map_size(@members)}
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

    <.sharing_panel :if={@sharing} sharing={@sharing} list={@list} />

    <.quick_add_form
      :if={@can_edit}
      placeholder={quick_add_placeholder(@list)}
      ai_enabled={@ai_enabled}
    />
    <p :if={!@can_edit} class="mt-4 text-sm opacity-60">
      <.icon name="hero-eye-micro" class="size-4" /> Shared with you to view only.
    </p>

    <.item_rows
      id="group-none"
      list={@list}
      sortable={@can_edit}
      items={visible_items(Map.get(@items, nil, []), @list, @show_done)}
      today={@today}
      scope={@current_scope}
      status_picker={@status_picker}
      selected_id={@item && @item.id}
      members={@members}
      can_edit={@can_edit}
    />

    <div
      id="sections"
      phx-hook={@can_edit && "Sortable"}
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
          can_edit={@can_edit}
        />
        <div :if={!section.collapsed}>
          <.item_rows
            id={"group-#{section.id}"}
            list={@list}
            section={section}
            sortable={@can_edit}
            items={visible_items(Map.get(@items, section.id, []), @list, @show_done)}
            today={@today}
            scope={@current_scope}
            status_picker={@status_picker}
            selected_id={@item && @item.id}
            members={@members}
            can_edit={@can_edit}
          />
          <form
            :if={@adding_to_section == section.id}
            id={"add-to-#{section.id}"}
            phx-submit="quick_add"
            phx-hook=".SectionAdd"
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
            <button type="button" phx-click="cancel_add_to_section" class="btn btn-sm btn-ghost">
              Done
            </button>
          </form>
          <button
            :if={@can_edit and @adding_to_section != section.id}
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
    <script :type={Phoenix.LiveView.ColocatedHook} name=".SectionAdd">
      export default {
        mounted() {
          this.handleEvent("quick-add:clear", () => {
            this.el.querySelectorAll("input[name=title]").forEach(i => i.value = "")
          })
        }
      }
    </script>

    <div :if={@can_edit} class="mt-6">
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
        <button type="button" phx-click="cancel_add_section" class="btn btn-sm btn-ghost">
          Cancel
        </button>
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
    """
  end

  defp view_pane(assigns) do
    assigns =
      assign(assigns, :row, %{
        today: assigns.today,
        scope: assigns.current_scope,
        status_picker: assigns.status_picker,
        selected_id: assigns.item && assigns.item.id
      })

    ~H"""
    <div class="flex items-center gap-2">
      <h1 class="text-2xl font-semibold tracking-tight">{view_title(@view)}</h1>
      <span :if={@view == :today} class="text-sm opacity-60">
        {Calendar.strftime(@today, "%A, %B %-d")}
      </span>
    </div>

    <.quick_add_form
      :if={@view in [:today, :upcoming]}
      ai_enabled={@ai_enabled}
      placeholder={
        if @view == :today,
          do: "Add a task for today… (q)  e.g. \"Call the vet 3pm #home\"",
          else: "Add a task… (q)  e.g. \"Dentist fri at 10am\""
      }
    />

    <%= case @view do %>
      <% :today -> %>
        <.agenda_section
          :if={@agenda.overdue != []}
          id="overdue"
          title="Overdue"
          title_class="text-error"
          items={@agenda.overdue}
          {@row}
        />
        <.agenda_section
          id="due-today"
          title="Today"
          items={@agenda.today}
          empty="Nothing else due today."
          {@row}
        />
      <% :upcoming -> %>
        <.agenda_section
          :if={@agenda.overdue != []}
          id="overdue"
          title="Overdue"
          title_class="text-error"
          items={@agenda.overdue}
          {@row}
        />
        <.agenda_section
          :for={{date, items} <- @agenda.days}
          id={"day-#{date}"}
          title={day_heading(date, @today)}
          items={items}
          empty="Nothing due."
          {@row}
        />
      <% :search -> %>
        <p :if={String.trim(@search_query) == ""} class="mt-6 text-sm opacity-60">
          Type in the search box to find items by title or notes.
        </p>
        <.agenda_section
          :if={String.trim(@search_query) != ""}
          id="search-results"
          title={"Results for \"#{@search_query}\""}
          items={@agenda.results}
          empty="No items match."
          {@row}
        />
      <% :assigned -> %>
        <.agenda_section
          id="assigned-items"
          title="Open items assigned to you"
          items={@agenda.items}
          empty="Nothing is assigned to you."
          {@row}
        />
    <% end %>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :title_class, :string, default: nil
  attr :items, :list, required: true
  attr :empty, :string, default: nil
  attr :today, Date, required: true
  attr :scope, :any, required: true
  attr :status_picker, :string, default: nil
  attr :selected_id, :string, default: nil

  defp agenda_section(assigns) do
    ~H"""
    <section id={@id} class="mt-6">
      <div class="flex items-center gap-2 border-b border-base-300 pb-1">
        <h2 class={["font-semibold", @title_class]}>{@title}</h2>
        <span :if={@items != []} class="text-xs opacity-50">{length(@items)}</span>
      </div>
      <.item_rows
        id={"#{@id}-items"}
        items={@items}
        show_list
        today={@today}
        scope={@scope}
        status_picker={@status_picker}
        selected_id={@selected_id}
      />
      <p :if={@items == [] and @empty} class="px-2 py-2 text-sm opacity-50">{@empty}</p>
    </section>
    """
  end

  attr :placeholder, :string, required: true
  attr :ai_enabled, :boolean, default: false

  defp quick_add_form(assigns) do
    ~H"""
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
        placeholder={@placeholder}
        class="flex-1 bg-transparent outline-none text-sm py-1"
      />
      <input :if={@ai_enabled} type="hidden" name="sort" value="" data-sort-flag />
      <button
        :if={@ai_enabled}
        id="quick-add-ai"
        type="button"
        data-ai-sort
        class="rounded p-1 text-primary opacity-60 transition hover:bg-base-200 hover:opacity-100"
        title="Add and sort with AI (Ctrl+Enter): splits it into items and files them"
      >
        <.icon name="hero-sparkles" class="size-5" />
      </button>
    </form>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".QuickAdd">
      export default {
        mounted() {
          const flag = () => this.el.querySelector("[data-sort-flag]")
          // The wand (or Ctrl/Cmd+Enter) submits with sort=true; a plain
          // Enter never does.
          const submitSorted = () => {
            if (!flag()) return
            flag().value = "true"
            this.el.requestSubmit()
            flag().value = ""
          }
          this.el.addEventListener("click", e => {
            if (e.target.closest("[data-ai-sort]")) submitSorted()
          })
          this.el.addEventListener("keydown", e => {
            if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) {
              e.preventDefault()
              submitSorted()
            }
          })
          this.handleEvent("quick-add:clear", () => {
            this.el.querySelectorAll("input[name=title]").forEach(i => i.value = "")
          })
        }
      }
    </script>
    """
  end

  attr :list, List, required: true
  attr :role, :atom, required: true
  attr :show_done, :boolean, required: true
  attr :done_count, :integer, required: true
  attr :member_count, :integer, required: true

  defp list_header(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-2">
      <h1 class="text-2xl font-semibold tracking-tight">{@list.name}</h1>
      <span :if={@list.kind != :tasks} class="badge badge-ghost badge-sm">{@list.kind}</span>
      <span
        :if={@member_count > 1}
        id="member-count"
        class="badge badge-ghost badge-sm"
        title="People who can see this list"
      >
        <.icon name="hero-user-group-micro" class="size-3.5" /> {@member_count}
      </span>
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
        :if={@list.kind == :checklist and @done_count > 0 and @role in [:owner, :edit]}
        type="button"
        phx-click="reset_list"
        class="btn btn-ghost btn-sm"
      >
        <.icon name="hero-arrow-uturn-left" class="size-4" /> Reset
      </button>
      <button
        :if={@role == :owner and not @list.inbox}
        id="share-button"
        type="button"
        phx-click="open_sharing"
        class="btn btn-ghost btn-sm"
        title="Share"
      >
        <.icon name="hero-user-plus" class="size-4" />
      </button>
      <button
        :if={@role == :owner}
        type="button"
        phx-click="edit_list"
        class="btn btn-ghost btn-sm"
        title="List settings"
      >
        <.icon name="hero-cog-6-tooth" class="size-4" />
      </button>
      <button
        :if={@role in [:edit, :view]}
        id="leave-list"
        type="button"
        phx-click="leave_list"
        data-confirm={"Leave \"#{@list.name}\"? You'll need a new invite to see it again."}
        class="btn btn-ghost btn-sm"
      >
        Leave
      </button>
    </div>
    """
  end

  attr :sharing, :map, required: true
  attr :list, List, required: true

  defp sharing_panel(assigns) do
    ~H"""
    <div id="sharing-panel" class="mt-4 rounded-box border border-base-300 bg-base-200/50 p-4">
      <div class="mb-2 flex items-center">
        <h2 class="font-semibold">Share "{@list.name}"</h2>
        <div class="flex-1" />
        <button type="button" phx-click="close_sharing" class="rounded p-1 hover:bg-base-300">
          <.icon name="hero-x-mark-micro" class="size-4" />
        </button>
      </div>
      <p class="mb-3 text-xs opacity-70">
        People you share with see this list and every list inside it. Editors can add,
        change and finish items; viewers can only look.
      </p>

      <form id="share-form" phx-submit="share_list" class="flex flex-wrap gap-2">
        <input
          type="email"
          name="email"
          required
          list="share-contacts"
          placeholder="Email address"
          autocomplete="off"
          class="input input-sm min-w-0 flex-1"
        />
        <datalist id="share-contacts">
          <option :for={email <- @sharing.contacts} value={email} />
        </datalist>
        <select name="role" class="select select-sm w-28">
          <option value="edit">Can edit</option>
          <option value="view">Can view</option>
        </select>
        <button class="btn btn-sm btn-primary">Share</button>
      </form>

      <ul :if={@sharing.shares != [] or @sharing.invites != []} class="mt-3 space-y-1 text-sm">
        <li :for={share <- @sharing.shares} id={"share-#{share.id}"} class="flex items-center gap-2">
          <.icon name="hero-user-micro" class="size-4 opacity-60" />
          <span class="min-w-0 flex-1 truncate">
            {User.display_name(share.user)}
            <span class="opacity-60">{share.user.email}</span>
          </span>
          <form id={"share-role-#{share.id}"} phx-change="set_share_role">
            <input type="hidden" name="share_id" value={share.id} />
            <select name="role" class="select select-xs">
              {Phoenix.HTML.Form.options_for_select(
                [{"Can edit", "edit"}, {"Can view", "view"}],
                to_string(share.role)
              )}
            </select>
          </form>
          <button
            type="button"
            phx-click="remove_share"
            phx-value-id={share.id}
            class="rounded p-1 hover:bg-base-300"
            title="Remove"
          >
            <.icon name="hero-x-mark-micro" class="size-4" />
          </button>
        </li>
        <li
          :for={invite <- @sharing.invites}
          id={"invite-#{invite.id}"}
          class="flex items-center gap-2"
        >
          <.icon name="hero-envelope-micro" class="size-4 opacity-60" />
          <span class="min-w-0 flex-1 truncate">
            {invite.email} <span class="opacity-60">invited</span>
          </span>
          <button
            type="button"
            phx-click="revoke_invite"
            phx-value-id={invite.id}
            class="rounded p-1 hover:bg-base-300"
            title="Cancel invite"
          >
            <.icon name="hero-x-mark-micro" class="size-4" />
          </button>
        </li>
      </ul>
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
  attr :can_edit, :boolean, default: true

  defp section_header(assigns) do
    ~H"""
    <div class="group flex items-center gap-2 border-b border-base-300 pb-1">
      <span
        :if={@can_edit}
        class="section-handle cursor-grab opacity-0 group-hover:opacity-40"
        title="Drag to reorder"
      >
        <.icon name="hero-bars-2-micro" class="size-4" />
      </span>
      <button
        type="button"
        phx-click="toggle_section_collapsed"
        phx-value-id={@section.id}
        disabled={!@can_edit}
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
        <div
          :if={@can_edit}
          class="flex gap-1 opacity-0 group-hover:opacity-100 focus-within:opacity-100"
        >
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
end
