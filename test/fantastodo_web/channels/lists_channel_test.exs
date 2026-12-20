defmodule FantastodoWeb.ListsChannelTest do
  use FantastodoWeb.ChannelCase, async: true

  import Fantastodo.AccountsFixtures

  alias Fantastodo.{ApiAuth, Todos}
  alias FantastodoWeb.ApiSocket

  setup do
    scope = user_scope_fixture()
    %{access_token: token} = ApiAuth.create_session(scope.user)
    {:ok, socket} = connect(ApiSocket, %{"token" => token})
    %{scope: scope, socket: socket}
  end

  test "rejects a bad token" do
    assert :error = connect(ApiSocket, %{"token" => "nope"})
  end

  test "pushes list changes", %{scope: scope, socket: socket} do
    {:ok, list} = Todos.create_list(scope, %{name: "Home"})
    {:ok, _, _socket} = subscribe_and_join(socket, "list:#{list.id}", %{})
    {:ok, _, _socket} = subscribe_and_join(socket, "lists", %{})

    {:ok, _} = Todos.create_item(scope, list, %{title: "Sweep"})
    list_id = list.id
    assert_push "list_changed", %{list_id: ^list_id}
    assert_push "lists_changed", %{}
  end

  test "can't join someone else's list", %{socket: socket} do
    other = user_scope_fixture()
    {:ok, list} = Todos.create_list(other, %{name: "Secret"})
    assert {:error, %{reason: "not_found"}} = subscribe_and_join(socket, "list:#{list.id}", %{})
  end
end
