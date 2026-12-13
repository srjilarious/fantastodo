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
end
