defmodule FantastodoWeb.ListsChannel do
  @moduledoc "Forwards `Fantastodo.Todos` PubSub broadcasts to API clients."
  use Phoenix.Channel

  alias Fantastodo.Todos

  @impl true
  def join("lists", _payload, socket) do
    Todos.subscribe_lists(socket.assigns.current_scope)
    {:ok, socket}
  end

  def join("list:" <> list_id, _payload, socket) do
    scope = socket.assigns.current_scope

    case Ecto.UUID.cast(list_id) do
      {:ok, id} ->
        try do
          Todos.get_list!(scope, id)
          Todos.subscribe_list(id)
          {:ok, socket}
        rescue
          Ecto.NoResultsError -> {:error, %{reason: "not_found"}}
        end

      :error ->
        {:error, %{reason: "not_found"}}
    end
  end

  @impl true
  def handle_info(:lists_changed, socket) do
    push(socket, "lists_changed", %{})
    {:noreply, socket}
  end

  def handle_info({:list_changed, list_id}, socket) do
    push(socket, "list_changed", %{list_id: list_id})
    {:noreply, socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}
end
