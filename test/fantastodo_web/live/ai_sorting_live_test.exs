defmodule FantastodoWeb.AiSortingLiveTest do
  use FantastodoWeb.ConnCase, async: true
  use Oban.Testing, repo: Fantastodo.Repo

  import Phoenix.LiveViewTest

  alias Fantastodo.{Accounts, Todos}
  alias Fantastodo.Accounts.User
  alias Fantastodo.Ai.SortWorker

  setup :register_and_log_in_user

  test "settings save a key, and turning off deletes it", %{conn: conn, scope: scope} do
    {:ok, view, _html} = live(conn, ~p"/settings")
    refute has_element?(view, "#ai-clear")

    view
    |> form("#ai-form", %{ai: %{ai_provider: "anthropic", ai_api_key: "sk-ant-x"}})
    |> render_submit()

    assert User.ai_configured?(Accounts.get_user!(scope.user.id))
    assert has_element?(view, "#ai-clear")

    view |> element("#ai-clear") |> render_click()
    refute User.ai_configured?(Accounts.get_user!(scope.user.id))
  end

  test "OpenAI needs a model name", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    html =
      view
      |> form("#ai-form", %{ai: %{ai_provider: "openai", ai_api_key: "sk-x", ai_model: ""}})
      |> render_submit()

    assert html =~ "name an OpenAI model"
  end

  test "the wand only shows with a key, and queues a sort", %{conn: conn, scope: scope} do
    {:ok, view, _html} = live(conn, ~p"/")
    refute has_element?(view, "#quick-add-ai")

    {:ok, _} = Accounts.update_user_ai(scope.user, %{ai_provider: "anthropic", ai_api_key: "k"})
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#quick-add-ai")

    view |> form("#quick-add", %{title: "milk and eggs"}) |> render_submit(%{sort: "true"})

    inbox = Todos.get_or_create_inbox(scope)

    assert [%{title: "milk and eggs", ai_sort: :pending} = item] =
             Todos.list_contents(scope, inbox).items[nil]

    assert has_element?(view, "#ai-sort-#{item.id}")
    assert_enqueued(worker: SortWorker, args: %{"item_id" => item.id})
  end

  test "AI sort from the item drawer", %{conn: conn, scope: scope} do
    {:ok, _} = Accounts.update_user_ai(scope.user, %{ai_provider: "anthropic", ai_api_key: "k"})
    {:ok, item} = Todos.create_item(scope, Todos.get_or_create_inbox(scope), %{title: "bread"})

    {:ok, view, _html} = live(conn, ~p"/lists/#{item.list_id}/items/#{item.id}")
    view |> element("#ai-sort-item") |> render_click()

    assert Todos.get_item!(scope, item.id).ai_sort == :pending
    assert_enqueued(worker: SortWorker, args: %{"item_id" => item.id})
  end
end
