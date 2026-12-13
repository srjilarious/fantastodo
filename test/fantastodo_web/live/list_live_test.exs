defmodule FantastodoWeb.ListLiveTest do
  use FantastodoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Fantastodo.Todos

  setup :register_and_log_in_user

  test "redirects to log in when signed out" do
    conn = build_conn()
    assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/")
  end

  test "shows the inbox and quick-adds with a priority", %{conn: conn, scope: scope} do
    {:ok, view, html} = live(conn, ~p"/")
    assert html =~ "Inbox"

    view |> form("#quick-add", %{title: "Buy stamps p2"}) |> render_submit()

    inbox = Todos.get_or_create_inbox(scope)
    assert [%{title: "Buy stamps", priority: 2}] = Todos.list_contents(scope, inbox).items[nil]
    assert render(view) =~ "Buy stamps"
  end

  test "clicking the bubble marks done and hides the item", %{conn: conn, scope: scope} do
    inbox = Todos.get_or_create_inbox(scope)
    {:ok, item} = Todos.create_item(scope, inbox, %{title: "Water plants"})
    {:ok, view, _html} = live(conn, ~p"/")

    render_hook(view, "set_status", %{"id" => item.id, "status" => "done"})

    assert Todos.get_item!(scope, item.id).status == :done
    refute view |> element("#item-#{item.id}") |> has_element?()
    assert render(view) =~ "Show done (1)"
  end

  test "opens the item drawer and saves edits", %{conn: conn, scope: scope} do
    {:ok, list} = Todos.create_list(scope, %{name: "Work"})
    {:ok, item} = Todos.create_item(scope, list, %{title: "Plan"})

    {:ok, view, _html} = live(conn, ~p"/lists/#{list.id}/items/#{item.id}")
    assert has_element?(view, "#item-drawer")

    view
    |> form("#item-form-#{item.id}", %{item: %{title: "Plan Q1", priority: "1"}})
    |> render_change()

    assert %{title: "Plan Q1", priority: 1} = Todos.get_item!(scope, item.id)
  end

  test "can't open another user's list", %{conn: conn} do
    other = Fantastodo.AccountsFixtures.user_scope_fixture()
    {:ok, list} = Todos.create_list(other, %{name: "Private"})

    assert_raise Ecto.NoResultsError, fn -> live(conn, ~p"/lists/#{list.id}") end
  end

  test "parse_quick_add/2" do
    import FantastodoWeb.ListLive, only: [parse_quick_add: 1, parse_quick_add: 2]

    assert parse_quick_add("Call mom p1") == %{"title" => "Call mom", "priority" => 1}
    assert parse_quick_add("map2 update") == %{"title" => "map2 update"}
    assert parse_quick_add("p3") == %{"title" => "p3", "priority" => 3}
    # Quantities only count in shopping lists.
    assert parse_quick_add("Milk x3") == %{"title" => "Milk x3"}
    assert parse_quick_add("Milk x3", :shopping) == %{"title" => "Milk", "quantity" => 3}

    assert parse_quick_add("2x chicken breast", :shopping) == %{
             "title" => "chicken breast",
             "quantity" => 2
           }

    assert parse_quick_add("Eggs ×12", :shopping) == %{"title" => "Eggs", "quantity" => 12}
  end

  test "shopping list: quick add with quantity, then add back from past items", %{
    conn: conn,
    scope: scope
  } do
    {:ok, list} = Todos.create_list(scope, %{name: "Groceries", kind: :shopping})
    {:ok, view, _html} = live(conn, ~p"/lists/#{list.id}")

    view |> form("#quick-add", %{title: "Milk x3"}) |> render_submit()
    assert [%{title: "Milk", quantity: 3} = milk] = Todos.list_contents(scope, list).items[nil]
    assert render(view) =~ "×3"

    render_hook(view, "set_status", %{"id" => milk.id, "status" => "done"})
    assert has_element?(view, "#past-#{milk.id}")
    refute has_element?(view, "#item-#{milk.id}")

    view |> element("#past-#{milk.id} button[title='Add back to the list']") |> render_click()
    assert %{status: :todo, quantity: 1, times_added: 2} = Todos.get_item!(scope, milk.id)
    assert has_element?(view, "#item-#{milk.id}")

    render_hook(view, "set_status", %{"id" => milk.id, "status" => "done"})
    view |> form("#past-search", %{q: "zzz"}) |> render_change()
    refute has_element?(view, "#past-#{milk.id}")
    assert render(view) =~ "No past items match."
  end

  describe "views" do
    test "Today lists overdue and due items, and quick add defaults to today", %{
      conn: conn,
      scope: scope
    } do
      inbox = Todos.get_or_create_inbox(scope)
      today = Fantastodo.Accounts.User.today(scope.user)

      {:ok, late} =
        Todos.create_item(scope, inbox, %{title: "Late", due_date: Date.add(today, -1)})

      {:ok, _} = Todos.create_item(scope, inbox, %{title: "Later", due_date: Date.add(today, 5)})

      {:ok, view, _html} = live(conn, ~p"/today")
      assert has_element?(view, "#overdue #item-#{late.id}")
      refute render(view) =~ "Later"

      view |> form("#quick-add", %{title: "Buy bread"}) |> render_submit()
      assert has_element?(view, "#due-today", "Buy bread")
    end

    test "Upcoming groups by day", %{conn: conn, scope: scope} do
      inbox = Todos.get_or_create_inbox(scope)
      day = Date.add(Fantastodo.Accounts.User.today(scope.user), 3)
      {:ok, item} = Todos.create_item(scope, inbox, %{title: "Dentist", due_date: day})

      {:ok, view, _html} = live(conn, ~p"/upcoming")
      assert has_element?(view, "#day-#{day} #item-#{item.id}")
    end

    test "search finds items and opens one", %{conn: conn, scope: scope} do
      inbox = Todos.get_or_create_inbox(scope)
      {:ok, item} = Todos.create_item(scope, inbox, %{title: "Renew passport"})

      {:ok, view, _html} = live(conn, ~p"/")
      view |> form("#sidebar-search", %{q: "passport"}) |> render_submit()
      assert_patch(view, ~p"/search?q=passport")
      assert has_element?(view, "#search-results #item-#{item.id}")

      view |> element("#item-#{item.id} button[phx-click=open_item]") |> render_click()
      assert has_element?(view, "#item-drawer")
    end
  end

  describe "drawer" do
    setup %{scope: scope} do
      inbox = Todos.get_or_create_inbox(scope)

      {:ok, item} =
        Todos.create_item(scope, inbox, %{title: "Pay bills", due_date: ~D[2030-01-03]})

      %{item: item, inbox: inbox}
    end

    test "sets a repeat from text", %{conn: conn, scope: scope, item: item, inbox: inbox} do
      {:ok, view, _html} = live(conn, ~p"/lists/#{inbox.id}/items/#{item.id}")

      view |> form("#repeat-form-#{item.id}", %{text: "nonsense"}) |> render_submit()
      assert render(view) =~ "Couldn&#39;t read"

      view |> form("#repeat-form-#{item.id}", %{text: "every 15th"}) |> render_submit()
      assert has_element?(view, "#repeat-description-#{item.id}", "every month on the 15th")
      assert %{due_date: ~D[2030-01-15]} = Todos.get_item!(scope, item.id)
    end

    test "adds and removes reminders", %{conn: conn, scope: scope, item: item, inbox: inbox} do
      {:ok, view, _html} = live(conn, ~p"/lists/#{inbox.id}/items/#{item.id}")

      view |> form("#reminder-form-#{item.id}", %{offset: "60"}) |> render_submit()
      [reminder] = Fantastodo.Reminders.list_reminders(scope, item)
      assert has_element?(view, "#reminder-#{reminder.id}", "1 hour before")

      view |> element("#reminder-#{reminder.id} button") |> render_click()
      refute has_element?(view, "#reminder-#{reminder.id}")
    end
  end

  describe "sharing" do
    test "shares a list and the member sees it read-only", %{conn: conn, scope: scope} do
      {:ok, list} = Todos.create_list(scope, %{name: "Trip"})
      {:ok, item} = Todos.create_item(scope, list, %{title: "Book hotel"})
      member = Fantastodo.AccountsFixtures.user_fixture()

      {:ok, view, _html} = live(conn, ~p"/lists/#{list.id}")
      view |> element("#share-button") |> render_click()

      view
      |> form("#share-form", %{email: member.email, role: "view"})
      |> render_submit()

      assert has_element?(view, "#sharing-panel", member.email)

      member_conn = log_in_user(build_conn(), member)
      {:ok, member_view, _html} = live(member_conn, ~p"/lists/#{list.id}")
      assert has_element?(member_view, "#shared-lists", "Trip")
      assert has_element?(member_view, "#bubble-#{item.id}[disabled]")
      refute has_element?(member_view, "#quick-add")
      assert has_element?(member_view, "#leave-list")
    end

    test "accepting an invite link", %{conn: conn} do
      owner = Fantastodo.AccountsFixtures.user_scope_fixture()
      {:ok, list} = Todos.create_list(owner, %{name: "Book club"})

      {:ok, :invited} =
        Fantastodo.Sharing.share_list(owner, list, "later@example.com", :edit, fn
          {:invite, token} -> "/invites/#{token}"
          _ -> "/"
        end)

      email = email_with_subject(~s(invited you to "Book club"))

      [token] = Regex.run(~r{/invites/(\S+)}, email.text_body, capture: :all_but_first)

      {:ok, view, _html} = live(conn, ~p"/invites/#{token}")
      view |> element("#accept-invite") |> render_click()
      assert_redirect(view, ~p"/lists/#{list.id}")
    end
  end

  # The next email sent to this process whose subject contains `text`
  # (skipping others, like the fixtures' login emails).
  defp email_with_subject(text) do
    receive do
      {:email, email} ->
        if String.contains?(email.subject, text), do: email, else: email_with_subject(text)
    after
      1000 -> flunk("no email with subject containing #{inspect(text)}")
    end
  end
end
