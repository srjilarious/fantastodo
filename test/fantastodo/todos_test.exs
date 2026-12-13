defmodule Fantastodo.TodosTest do
  use Fantastodo.DataCase, async: true

  import Fantastodo.AccountsFixtures

  alias Fantastodo.Todos

  setup do
    %{scope: user_scope_fixture()}
  end

  defp titles(scope, list, section_id \\ nil) do
    Todos.list_contents(scope, list).items |> Map.get(section_id, []) |> Enum.map(& &1.title)
  end

  describe "inbox" do
    test "is created once per user", %{scope: scope} do
      inbox = Todos.get_or_create_inbox(scope)
      assert inbox.inbox
      assert Todos.get_or_create_inbox(scope).id == inbox.id
    end

    test "can't be deleted or nested", %{scope: scope} do
      inbox = Todos.get_or_create_inbox(scope)
      {:ok, other} = Todos.create_list(scope, %{name: "Other"})
      assert {:error, :inbox} = Todos.delete_list(scope, inbox)
      assert {:error, :inbox} = Todos.move_list(scope, inbox, other.id)
    end
  end

  describe "access" do
    test "other users' lists and items are not visible", %{scope: scope} do
      {:ok, list} = Todos.create_list(scope, %{name: "Mine"})
      {:ok, item} = Todos.create_item(scope, list, %{title: "Secret"})
      other = user_scope_fixture()

      assert_raise Ecto.NoResultsError, fn -> Todos.get_list!(other, list.id) end
      assert_raise Ecto.NoResultsError, fn -> Todos.get_item!(other, item.id) end
      assert_raise Ecto.NoResultsError, fn -> Todos.create_item(other, list, %{title: "x"}) end
      assert Todos.list_tree(other) == []
    end
  end

  describe "list tree" do
    test "nests lists and refuses cycles", %{scope: scope} do
      {:ok, home} = Todos.create_list(scope, %{name: "Home"})
      {:ok, chores} = Todos.create_list(scope, %{name: "Chores"}, home.id)
      {:ok, garden} = Todos.create_list(scope, %{name: "Garden"}, chores.id)

      assert [
               %{
                 list: %{name: "Home"},
                 children: [%{list: %{name: "Chores"}, children: [%{list: %{name: "Garden"}}]}]
               }
             ] =
               Todos.list_tree(scope)

      assert {:error, :cycle} = Todos.move_list(scope, home, garden.id)
      assert {:error, :cycle} = Todos.move_list(scope, home, home.id)
      assert {:ok, %{parent_id: nil}} = Todos.move_list(scope, garden, nil)
    end

    test "reorders siblings with before_id", %{scope: scope} do
      {:ok, a} = Todos.create_list(scope, %{name: "A"})
      {:ok, _b} = Todos.create_list(scope, %{name: "B"})
      {:ok, c} = Todos.create_list(scope, %{name: "C"})

      Todos.move_list(scope, c, nil, a.id)
      assert Enum.map(Todos.list_tree(scope), & &1.list.name) == ["C", "A", "B"]

      Todos.move_list(scope, c, nil, nil)
      assert Enum.map(Todos.list_tree(scope), & &1.list.name) == ["A", "B", "C"]
    end
  end

  describe "items" do
    setup %{scope: scope} do
      {:ok, list} = Todos.create_list(scope, %{name: "Work"})
      %{list: list}
    end

    test "are appended in order and log a created event", %{scope: scope, list: list} do
      {:ok, first} = Todos.create_item(scope, list, %{title: "One"})
      {:ok, _} = Todos.create_item(scope, list, %{title: "Two"})
      assert titles(scope, list) == ["One", "Two"]
      assert [%{kind: :created}] = Todos.item_events(scope, first)
    end

    test "move between sections and lists, before a given item", %{scope: scope, list: list} do
      {:ok, section} = Todos.create_section(scope, list, %{name: "Later"})
      {:ok, a} = Todos.create_item(scope, list, %{title: "A"})
      {:ok, b} = Todos.create_item(scope, list, %{title: "B"}, section.id)
      {:ok, _c} = Todos.create_item(scope, list, %{title: "C"}, section.id)

      {:ok, _} = Todos.move_item(scope, a, list.id, section.id, b.id)
      assert titles(scope, list) == []
      assert titles(scope, list, section.id) == ["A", "B", "C"]

      {:ok, other} = Todos.create_list(scope, %{name: "Other"})
      {:ok, moved} = Todos.move_item(scope, b, other.id, nil)
      assert moved.list_id == other.id
      assert titles(scope, other) == ["B"]
      assert Enum.any?(Todos.item_events(scope, moved), &(&1.kind == :moved))
    end

    test "a section from another list is refused", %{scope: scope, list: list} do
      {:ok, other} = Todos.create_list(scope, %{name: "Other"})
      {:ok, section} = Todos.create_section(scope, other, %{name: "S"})

      assert_raise Ecto.NoResultsError, fn ->
        Todos.create_item(scope, list, %{title: "x"}, section.id)
      end
    end

    test "status changes keep completed_at and history", %{scope: scope, list: list} do
      {:ok, item} = Todos.create_item(scope, list, %{title: "Ship it"})
      {:ok, done} = Todos.set_status(scope, item, :done)
      assert done.completed_at
      {:ok, reopened} = Todos.set_status(scope, done, :todo)
      assert reopened.completed_at == nil

      assert [
               %{kind: :status, data: %{"to" => "todo"}},
               %{kind: :status, data: %{"to" => "done"}},
               %{kind: :created}
             ] =
               Todos.item_events(scope, item)
    end

    test "update only logs real changes and drops a time without a date", %{
      scope: scope,
      list: list
    } do
      {:ok, item} =
        Todos.create_item(scope, list, %{
          title: "T",
          due_date: ~D[2027-01-02],
          due_time: ~T[09:00:00]
        })

      {:ok, _} = Todos.update_item(scope, item, %{"title" => "T"})
      assert length(Todos.item_events(scope, item)) == 1

      {:ok, updated} = Todos.update_item(scope, item, %{"due_date" => ""})
      assert updated.due_date == nil and updated.due_time == nil
      assert [%{kind: :edited, data: %{"fields" => fields}} | _] = Todos.item_events(scope, item)
      assert "due_date" in fields
    end

    test "reset_list sets done items back to todo", %{scope: scope, list: list} do
      {:ok, item} = Todos.create_item(scope, list, %{title: "Milk"})
      {:ok, _} = Todos.set_status(scope, item, :done)
      assert {:ok, 1} = Todos.reset_list(scope, list)
      assert Todos.get_item!(scope, item.id).status == :todo
    end

    test "open_counts ignores done items", %{scope: scope, list: list} do
      {:ok, a} = Todos.create_item(scope, list, %{title: "A"})
      {:ok, _} = Todos.create_item(scope, list, %{title: "B"})
      {:ok, _} = Todos.set_status(scope, a, :done)
      assert Todos.open_counts(scope) == %{list.id => 1}
    end
  end

  describe "next_status/3" do
    test "follows the user's status cycle", %{scope: scope} do
      list = %Fantastodo.Todos.List{kind: :tasks}
      item = %Fantastodo.Todos.Item{status: :todo}
      assert Todos.next_status(scope, item, list) == :done

      progress = %{scope | user: %{scope.user | status_cycle: :todo_progress_done}}
      assert Todos.next_status(progress, item, list) == :in_progress
      assert Todos.next_status(progress, %{item | status: :in_progress}, list) == :done
      assert Todos.next_status(progress, %{item | status: :done}, list) == :todo
      assert Todos.next_status(scope, %{item | status: :blocked}, list) == :todo
    end

    test "shopping and checklist items just toggle", %{scope: scope} do
      progress = %{scope | user: %{scope.user | status_cycle: :todo_progress_done}}
      item = %Fantastodo.Todos.Item{status: :todo}

      for kind <- [:shopping, :checklist] do
        list = %Fantastodo.Todos.List{kind: kind}
        assert Todos.next_status(progress, item, list) == :done
        assert Todos.next_status(progress, %{item | status: :done}, list) == :todo
      end
    end
  end

  describe "shopping lists" do
    setup %{scope: scope} do
      {:ok, list} = Todos.create_list(scope, %{name: "Groceries", kind: :shopping})
      %{list: list}
    end

    test "adding a past item brings it back with the new quantity", %{scope: scope, list: list} do
      {:ok, milk} = Todos.add_shopping_item(scope, list, %{"title" => "Milk"})
      {:ok, _} = Todos.set_status(scope, milk, :done)

      {:ok, again} = Todos.add_shopping_item(scope, list, %{"title" => "milk", "quantity" => 3})
      assert again.id == milk.id
      assert %{status: :todo, quantity: 3, times_added: 2, completed_at: nil} = again
      assert [%{kind: :readded, data: %{"quantity" => 3}} | _] = Todos.item_events(scope, milk)
    end

    test "adding an item already on the list adds to its quantity", %{scope: scope, list: list} do
      {:ok, eggs} = Todos.add_shopping_item(scope, list, %{"title" => "Eggs", "quantity" => 2})
      {:ok, more} = Todos.add_shopping_item(scope, list, %{"title" => "Eggs"})
      assert more.id == eggs.id
      assert more.quantity == 3
    end

    test "past items sort by times added, then most recent", %{scope: scope, list: list} do
      bought = fn title, times ->
        {:ok, item} = Todos.add_shopping_item(scope, list, %{"title" => title})

        Enum.each(1..times, fn n ->
          {:ok, item} = if n > 1, do: Todos.add_back(scope, item), else: {:ok, item}
          {:ok, _} = Todos.set_status(scope, item, :done)
        end)
      end

      bought.("Milk", 1)
      bought.("Eggs", 3)
      bought.("Bread", 1)

      done = Todos.list_contents(scope, list).items[nil] |> Enum.filter(&(&1.status == :done))
      [first | rest] = Todos.sort_past_items(done)
      assert first.title == "Eggs"
      assert Enum.map(rest, & &1.title) |> Enum.sort() == ["Bread", "Milk"]
    end

    test "quantity must be positive", %{scope: scope, list: list} do
      {:ok, item} = Todos.add_shopping_item(scope, list, %{"title" => "Rice"})
      assert {:error, changeset} = Todos.update_item(scope, item, %{"quantity" => 0})
      assert %{quantity: [_]} = errors_on(changeset)
    end
  end
end
