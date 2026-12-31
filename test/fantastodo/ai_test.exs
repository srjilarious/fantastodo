defmodule Fantastodo.AiTest do
  use Fantastodo.DataCase, async: true
  use Oban.Testing, repo: Fantastodo.Repo

  import Fantastodo.AccountsFixtures

  alias Fantastodo.{Accounts, Ai, Todos}
  alias Fantastodo.Accounts.{Scope, User}
  alias Fantastodo.Ai.{SortWorker, Vault}
  alias Fantastodo.Todos.Item

  setup do
    {:ok, user} =
      Accounts.update_user_ai(user_fixture(), %{ai_provider: "anthropic", ai_api_key: "sk-test"})

    scope = Scope.for_user(user)
    {:ok, groceries} = Todos.create_list(scope, %{name: "Groceries", kind: :shopping})
    {:ok, target} = Todos.create_section(scope, groceries, %{name: "Target"})
    {:ok, costco} = Todos.create_section(scope, groceries, %{name: "Costco"})

    %{scope: scope, groceries: groceries, target: target, costco: costco}
  end

  # Answers Claude requests with `items`, sending each request to the test.
  defp stub_claude(items) do
    test = self()

    Req.Test.stub(Ai, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:request, conn, Jason.decode!(body)})

      Req.Test.json(conn, %{
        "stop_reason" => "end_turn",
        "content" => [
          %{"type" => "thinking", "thinking" => ""},
          %{"type" => "text", "text" => Jason.encode!(%{"items" => items})}
        ]
      })
    end)
  end

  defp wanted(title, list_id, section_id, extra \\ %{}) do
    Map.merge(
      %{
        "title" => title,
        "list_id" => list_id,
        "section_id" => section_id,
        "due_date" => nil,
        "due_time" => nil,
        "repeat" => nil,
        "priority" => nil,
        "quantity" => nil
      },
      extra
    )
  end

  defp run_sort(scope, item) do
    perform_job(SortWorker, %{"user_id" => scope.user.id, "item_id" => item.id})
  end

  defp titles(scope, list, section) do
    Todos.list_contents(scope, list).items
    |> Map.get(section && section.id, [])
    |> Enum.map(& &1.title)
  end

  test "the API key is stored encrypted and a blank one keeps it", %{scope: scope} do
    user = Repo.reload!(scope.user)
    assert user.ai_api_key_encrypted != "sk-test"
    assert Vault.decrypt(user.ai_api_key_encrypted) == {:ok, "sk-test"}
    assert User.ai_configured?(user)

    {:ok, user} = Accounts.update_user_ai(user, %{ai_model: "claude-sonnet-5-5", ai_api_key: ""})
    assert Vault.decrypt(user.ai_api_key_encrypted) == {:ok, "sk-test"}

    {:ok, user} = Accounts.clear_user_ai(user)
    refute User.ai_configured?(user)
  end

  test "a spoken capture becomes six items in two sections", ctx do
    %{scope: scope, groceries: g, target: t, costco: c} = ctx

    text =
      "Add milk, eggs and bacon to the Target grocery list and Diet Coke, " <>
        "La Croix and deli meat to the Costco one"

    {:ok, item, true} = Ai.capture(scope, text)
    assert item.ai_sort == :pending
    assert item.title == text
    assert_enqueued(worker: SortWorker, args: %{"item_id" => item.id})

    stub_claude([
      wanted("Milk", g.id, t.id),
      wanted("Eggs", g.id, t.id),
      wanted("Bacon", g.id, t.id),
      wanted("Diet Coke", g.id, c.id),
      wanted("La Croix", g.id, c.id),
      wanted("Deli meat", g.id, c.id, %{"quantity" => 2})
    ])

    assert :ok = run_sort(scope, item)

    assert_received {:request, conn, body}
    assert Plug.Conn.get_req_header(conn, "x-api-key") == ["sk-test"]
    assert body["model"] == "claude-opus-5-5"
    assert body["output_config"]["effort"] == "low"
    assert body["output_config"]["format"]["type"] == "json_schema"
    assert body["fallbacks"] == "default"
    [%{"content" => prompt}] = body["messages"]
    assert prompt =~ "section Costco section_id=#{c.id}"
    assert prompt =~ text

    assert titles(scope, g, t) == ["Milk", "Eggs", "Bacon"]
    assert titles(scope, g, c) == ["Diet Coke", "La Croix", "Deli meat"]
    assert Repo.get_by!(Item, title: "Deli meat").quantity == 2

    # The capture itself became "Milk", keeping its id and history.
    moved = Repo.get!(Item, item.id)
    assert moved.title == "Milk"
    assert moved.ai_sort == nil
    assert Todos.list_contents(scope, Todos.get_or_create_inbox(scope)).items == %{}
  end

  test "unknown ids leave items where the capture was", %{scope: scope, groceries: g, target: t} do
    {:ok, item} = Todos.create_item(scope, g, %{"title" => "apples and pears"}, t.id)
    {:ok, item} = Ai.request_sort(scope, item)

    stub_claude([
      wanted("Apples", nil, nil),
      wanted("Pears", Ecto.UUID.generate(), Ecto.UUID.generate())
    ])

    assert :ok = run_sort(scope, item)
    assert titles(scope, g, t) == ["Apples", "Pears"]
  end

  test "dates and repeats are read in tasks lists", %{scope: scope} do
    {:ok, home} = Todos.create_list(scope, %{name: "Home"})
    {:ok, item, true} = Ai.capture(scope, "pay rent on the first of every month at 9")

    stub_claude([
      wanted("Pay rent", home.id, nil, %{
        "due_date" => "2027-01-01",
        "repeat" => "every month on the 1st",
        "due_time" => "09:00",
        "priority" => 1
      })
    ])

    assert :ok = run_sort(scope, item)
    item = Repo.get!(Item, item.id)
    assert item.list_id == home.id
    assert item.due_date == ~D[2027-01-01]
    assert item.due_time == ~T[09:00:00]
    assert item.priority == 1
    assert %{"type" => "monthly_day", "day" => 1} = item.recurrence
  end

  test "OpenAI answers are read too", %{scope: scope, groceries: g} do
    {:ok, user} =
      Accounts.update_user_ai(scope.user, %{ai_provider: "openai", ai_model: "gpt-test"})

    scope = Scope.for_user(user)
    {:ok, item, true} = Ai.capture(scope, "bread")
    test = self()

    Req.Test.stub(Ai, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:request, conn, Jason.decode!(body)})
      answer = Jason.encode!(%{"items" => [wanted("Bread", g.id, nil)]})
      Req.Test.json(conn, %{"choices" => [%{"message" => %{"content" => answer}}]})
    end)

    assert :ok = run_sort(scope, item)
    assert_received {:request, conn, body}
    assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer sk-test"]
    assert body["model"] == "gpt-test"
    assert body["response_format"]["json_schema"]["strict"] == true
    assert Repo.get!(Item, item.id).list_id == g.id
  end

  test "a refused key marks the item failed without retrying", %{scope: scope} do
    {:ok, item, true} = Ai.capture(scope, "milk")

    Req.Test.stub(Ai, fn conn ->
      conn
      |> Plug.Conn.put_status(401)
      |> Req.Test.json(%{"error" => %{"message" => "invalid x-api-key"}})
    end)

    assert {:cancel, "Claude: invalid x-api-key"} = run_sort(scope, item)
    item = Repo.get!(Item, item.id)
    assert item.ai_sort == :failed
    assert item.title == "milk"

    assert [%{data: %{"state" => "failed", "reason" => "Claude: invalid x-api-key"}} | _] =
             Todos.item_events(scope, item) |> Enum.filter(&(&1.kind == :ai_sort))
  end

  test "rate limits are retried while attempts remain", %{scope: scope} do
    {:ok, item, true} = Ai.capture(scope, "milk")

    Req.Test.stub(Ai, fn conn ->
      conn
      |> Plug.Conn.put_status(429)
      |> Req.Test.json(%{"error" => %{"message" => "slow down"}})
    end)

    assert {:error, _} = run_sort(scope, item)
    assert Repo.get!(Item, item.id).ai_sort == :pending
  end

  test "without a key, a capture is a plain quick add" do
    scope = user_scope_fixture()
    assert {:ok, item, false} = Ai.capture(scope, "Call mom tomorrow")
    assert item.title == "Call mom"
    assert item.ai_sort == nil
    assert {:error, :not_configured} = Ai.request_sort(scope, item)
  end
end
