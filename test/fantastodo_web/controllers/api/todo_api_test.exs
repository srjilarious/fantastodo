defmodule FantastodoWeb.Api.TodoApiTest do
  use FantastodoWeb.ConnCase, async: true

  import Fantastodo.AccountsFixtures

  alias Fantastodo.{ApiAuth, Todos}

  setup do
    scope = user_scope_fixture()
    %{access_token: token} = ApiAuth.create_session(scope.user, "test")
    conn = build_conn() |> put_req_header("authorization", "Bearer " <> token)
    %{conn: conn, scope: scope}
  end

  test "lists the tree with the inbox and shared lists", %{conn: conn, scope: scope} do
    {:ok, home} = Todos.create_list(scope, %{name: "Home"})
    {:ok, _} = Todos.create_list(scope, %{name: "Chores"}, home.id)

    body = conn |> get(~p"/api/lists") |> json_response(200)
    names = Enum.map(body["lists"], & &1["name"])
    assert "Inbox" in names

    assert %{"children" => [%{"name" => "Chores"}], "role" => "owner"} =
             Enum.find(body["lists"], &(&1["name"] == "Home"))

    assert body["shared"] == []
  end

  test "quick add parses tags, priority and dates", %{conn: conn, scope: scope} do
    {:ok, home} = Todos.create_list(scope, %{name: "Home"})

    body =
      conn
      |> post(~p"/api/quick_add", %{text: "Fix sink tomorrow p1 #home"})
      |> json_response(201)

    tomorrow = Date.add(Fantastodo.Accounts.User.today(scope.user), 1) |> Date.to_iso8601()

    assert %{
             "title" => "Fix sink",
             "priority" => 1,
             "due_date" => ^tomorrow,
             "list_name" => "Home"
           } = body["item"]

    assert body["item"]["list_id"] == home.id
  end

  test "creates, edits, completes and deletes items", %{conn: conn, scope: scope} do
    inbox = Todos.get_or_create_inbox(scope)

    %{"item" => %{"id" => id}} =
      conn |> post(~p"/api/lists/#{inbox.id}/items", %{title: "Call bank"}) |> json_response(201)

    assert %{"item" => %{"priority" => 2}} =
             conn |> patch(~p"/api/items/#{id}", %{priority: 2}) |> json_response(200)

    assert %{"item" => %{"status" => "done"}} =
             conn |> post(~p"/api/items/#{id}/status", %{status: "next"}) |> json_response(200)

    assert %{"events" => [_ | _]} = conn |> get(~p"/api/items/#{id}") |> json_response(200)

    conn |> delete(~p"/api/items/#{id}") |> response(204)
    assert_error_sent 404, fn -> get(conn, ~p"/api/items/#{id}") end
  end

  test "sets a repeat from text", %{conn: conn, scope: scope} do
    inbox = Todos.get_or_create_inbox(scope)
    {:ok, item} = Todos.create_item(scope, inbox, %{title: "Trash", due_date: ~D[2030-01-03]})

    body =
      conn
      |> patch(~p"/api/items/#{item.id}", %{recurrence_text: "every 2nd tue at 6pm"})
      |> json_response(200)

    assert %{"recurrence_text" => "every month on the 2nd Tue", "due_time" => "18:00"} =
             body["item"]

    assert %{"error" => %{"code" => "unreadable_repeat"}} =
             conn
             |> patch(~p"/api/items/#{item.id}", %{recurrence_text: "whenever"})
             |> json_response(422)
  end

  test "validation errors come back as fields", %{conn: conn, scope: scope} do
    inbox = Todos.get_or_create_inbox(scope)
    body = conn |> post(~p"/api/lists/#{inbox.id}/items", %{title: ""}) |> json_response(422)
    assert %{"error" => %{"code" => "invalid", "fields" => %{"title" => [_]}}} = body
  end

  test "shopping: add back a past item with a quantity", %{conn: conn, scope: scope} do
    {:ok, list} = Todos.create_list(scope, %{name: "Groceries", kind: :shopping})
    {:ok, milk} = Todos.create_item(scope, list, %{title: "Milk"})
    {:ok, _} = Todos.set_status(scope, milk, :done)

    body = conn |> post(~p"/api/items/#{milk.id}/add_back", %{quantity: 3}) |> json_response(200)
    assert %{"status" => "todo", "quantity" => 3, "times_added" => 2} = body["item"]

    # The list includes done items for the past-items section.
    assert %{"items" => [_], "list" => %{"kind" => "shopping"}} =
             conn |> get(~p"/api/lists/#{list.id}") |> json_response(200)
  end

  test "reminders and the today view", %{conn: conn, scope: scope} do
    inbox = Todos.get_or_create_inbox(scope)
    today = Fantastodo.Accounts.User.today(scope.user)

    {:ok, item} =
      Todos.create_item(scope, inbox, %{
        title: "Dentist",
        due_date: Date.add(today, 1),
        due_time: ~T[15:00:00]
      })

    %{"reminder" => %{"id" => rid, "offset_minutes" => 60}} =
      conn
      |> post(~p"/api/items/#{item.id}/reminders", %{offset_minutes: 60})
      |> json_response(201)

    conn |> delete(~p"/api/reminders/#{rid}") |> response(204)

    assert %{"items" => []} = conn |> get(~p"/api/today") |> json_response(200)

    assert %{"items" => [%{"title" => "Dentist"}]} =
             conn |> get(~p"/api/upcoming") |> json_response(200)

    assert %{"items" => [%{"title" => "Dentist"}]} =
             conn |> get(~p"/api/search?q=dent") |> json_response(200)
  end

  test "can't see other people's lists", %{conn: conn} do
    other = user_scope_fixture()
    {:ok, list} = Todos.create_list(other, %{name: "Secret"})
    assert_error_sent 404, fn -> get(conn, ~p"/api/lists/#{list.id}") end
  end

  test "viewers get 403 on changes", %{conn: conn, scope: scope} do
    owner = user_scope_fixture()
    {:ok, list} = Todos.create_list(owner, %{name: "Trip"})
    {:ok, item} = Todos.create_item(owner, list, %{title: "Pack"})

    {:ok, :shared} =
      Fantastodo.Sharing.share_list(owner, list, scope.user.email, :view, fn _ -> "/" end)

    assert %{"shared" => [%{"name" => "Trip", "role" => "view"}]} =
             conn |> get(~p"/api/lists") |> json_response(200)

    {403, _, body} =
      assert_error_sent 403, fn ->
        post(conn, ~p"/api/items/#{item.id}/status", %{status: "done"})
      end

    assert %{"error" => %{"code" => "forbidden"}} = Jason.decode!(body)
  end

  test "registers and removes push devices", %{conn: conn, scope: scope} do
    conn
    |> post(~p"/api/devices", %{
      provider: "unified_push",
      token: "https://ntfy.example.com/up123",
      name: "Pixel"
    })
    |> json_response(201)

    assert [%{provider: :unified_push}] = Fantastodo.Push.list_devices(scope)

    bad =
      conn
      |> post(~p"/api/devices", %{provider: "unified_push", token: "http://insecure"})
      |> json_response(422)

    assert bad["error"]["fields"]["token"]

    conn |> delete(~p"/api/devices", %{token: "https://ntfy.example.com/up123"}) |> response(204)
    assert Fantastodo.Push.list_devices(scope) == []
  end

  describe "AI sorting" do
    test "quick add with sort queues the capture when a key is saved", %{conn: conn, scope: scope} do
      {:ok, _} =
        Fantastodo.Accounts.update_user_ai(scope.user, %{
          ai_provider: "anthropic",
          ai_api_key: "k"
        })

      body =
        conn
        |> post(~p"/api/quick_add", %{text: "milk and eggs tomorrow", sort: true})
        |> json_response(201)

      assert body["sorting"] == true
      assert body["item"]["title"] == "milk and eggs tomorrow"
      assert body["item"]["ai_sort"] == "pending"
      assert %{"user" => %{"ai_sort" => true}} = conn |> get(~p"/api/me") |> json_response(200)
    end

    test "without a key, sort falls back to quick add and /sort is refused", %{conn: conn} do
      body =
        conn
        |> post(~p"/api/quick_add", %{text: "Call mom p1", sort: true})
        |> json_response(201)

      assert %{"sorting" => false, "item" => %{"title" => "Call mom", "priority" => 1}} = body

      assert %{"error" => %{"code" => "ai_not_configured"}} =
               conn |> post(~p"/api/items/#{body["item"]["id"]}/sort") |> json_response(422)
    end

    test "/sort marks an item pending", %{conn: conn, scope: scope} do
      {:ok, _} =
        Fantastodo.Accounts.update_user_ai(scope.user, %{
          ai_provider: "anthropic",
          ai_api_key: "k"
        })

      {:ok, item} = Todos.create_item(scope, Todos.get_or_create_inbox(scope), %{"title" => "x"})

      assert %{"item" => %{"ai_sort" => "pending"}} =
               conn |> post(~p"/api/items/#{item.id}/sort") |> json_response(202)
    end
  end
end
