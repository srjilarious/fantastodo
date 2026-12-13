defmodule Fantastodo.Todos.TodoistImportTest do
  use Fantastodo.DataCase, async: true

  import Fantastodo.AccountsFixtures

  alias Fantastodo.{Accounts, Todos}
  alias Fantastodo.Accounts.Scope
  alias Fantastodo.Todos.TodoistImport

  @data %{
    "projects" => [
      %{"id" => "p-inbox", "name" => "Inbox", "inbox_project" => true, "child_order" => 0},
      %{"id" => "p-home", "name" => "Home", "parent_id" => nil, "child_order" => 1},
      # Child listed before its parent on purpose.
      %{"id" => "p-chores", "name" => "Chores", "parent_id" => "p-home", "child_order" => 0},
      %{"id" => "p-old", "name" => "Old", "is_archived" => true, "child_order" => 2}
    ],
    "sections" => [
      %{"id" => "s-costco", "name" => "Costco", "project_id" => "p-home", "section_order" => 1}
    ],
    "items" => [
      %{
        "id" => "t1",
        "content" => "Inbox task",
        "project_id" => "p-inbox",
        "priority" => 4,
        "child_order" => 1
      },
      %{
        "id" => "t2",
        "content" => "Milk",
        "project_id" => "p-home",
        "section_id" => "s-costco",
        "priority" => 1,
        "labels" => ["errand"],
        "child_order" => 1,
        "due" => %{"date" => "2027-01-05", "is_recurring" => true, "string" => "every week"}
      },
      %{
        "id" => "t3",
        "content" => "Whole milk",
        "description" => "the big one",
        "project_id" => "p-home",
        "section_id" => "s-costco",
        "parent_id" => "t2",
        "child_order" => 1
      },
      %{
        "id" => "t4",
        "content" => "Eggs",
        "project_id" => "p-home",
        "section_id" => "s-costco",
        "child_order" => 2
      },
      %{
        "id" => "t5",
        "content" => "Sweep",
        "project_id" => "p-chores",
        "child_order" => 1,
        "due" => %{"date" => "2027-01-05T15:00:00Z"}
      },
      %{"id" => "t6", "content" => "Deleted", "project_id" => "p-home", "is_deleted" => true},
      %{
        "id" => "t7",
        "content" => "Odd repeat",
        "project_id" => "p-home",
        "child_order" => 3,
        "due" => %{"date" => "2027-01-05", "is_recurring" => true, "string" => "every 3 hours"}
      }
    ],
    "reminders" => [
      %{"id" => "r1", "item_id" => "t5", "type" => "relative", "minute_offset" => 30},
      %{"id" => "r2", "item_id" => "t5", "type" => "location"},
      %{
        "id" => "r3",
        "item_id" => "t2",
        "type" => "absolute",
        "due" => %{"date" => "2027-01-04T18:00:00"}
      }
    ]
  }

  setup do
    user = user_fixture()
    {:ok, user} = Accounts.update_user_preferences(user, %{timezone: "America/Chicago"})
    %{scope: Scope.for_user(user)}
  end

  test "imports lists, sections and items", %{scope: scope} do
    assert {:ok,
            %{
              lists: 2,
              sections: 1,
              items: 6,
              skipped: 0,
              reminders: 2,
              unconverted_repeats: 1
            }} = TodoistImport.import_data(scope, @data)

    [inbox, %{list: home, children: [%{list: chores}]}] = Todos.list_tree(scope)
    assert inbox.list.inbox
    assert home.name == "Home"
    assert chores.name == "Chores"

    inbox_items = Todos.list_contents(scope, inbox.list).items[nil]
    assert [%{title: "Inbox task", priority: 1}] = inbox_items

    %{sections: [costco], items: items} = Todos.list_contents(scope, home)
    assert costco.name == "Costco"

    # The subtask follows its parent, flattened into the same section.
    assert [milk, whole, eggs] = items[costco.id]
    assert {milk.title, whole.title, eggs.title} == {"Milk", "Whole milk", "Eggs"}
    assert milk.priority == 4
    assert milk.labels == ["errand"]
    assert milk.due_date == ~D[2027-01-05]
    assert milk.todoist_recurrence == "every week"
    # Jan 5 2027 is a Tuesday.
    assert milk.recurrence == %{"type" => "weekly", "every" => 1, "days" => [2]}
    assert whole.body == "Subtask of: Milk\n\nthe big one"

    # 15:00 UTC is 9:00 in Chicago.
    assert [%{due_date: ~D[2027-01-05], due_time: ~T[09:00:00]} = sweep] =
             Todos.list_contents(scope, chores).items[nil]

    # 30 minutes before 9:00 Chicago time.
    assert [%{kind: :relative, offset_minutes: 30, fire_at: ~U[2027-01-05 14:30:00Z]}] =
             Fantastodo.Reminders.list_reminders(scope, sweep)

    # Absolute reminder: 18:00 floating local time.
    assert [%{kind: :absolute, at: ~U[2027-01-05 00:00:00Z]}] =
             Fantastodo.Reminders.list_reminders(scope, milk)

    odd = Enum.find(items[nil], &(&1.title == "Odd repeat"))
    assert odd.recurrence == nil
    assert odd.todoist_recurrence == "every 3 hours"
  end

  test "running it again skips what's already there", %{scope: scope} do
    {:ok, _} = TodoistImport.import_data(scope, @data)

    assert {:ok, %{lists: 0, sections: 0, items: 0, skipped: 6, reminders: 0}} =
             TodoistImport.import_data(scope, @data)
  end

  describe "parse_due/2" do
    test "handles dates, floating times and UTC times" do
      assert TodoistImport.parse_due(nil, "Etc/UTC") == {nil, nil}

      assert TodoistImport.parse_due(%{"date" => "2027-03-01"}, "Etc/UTC") ==
               {~D[2027-03-01], nil}

      assert TodoistImport.parse_due(%{"date" => "2027-03-01T10:30:00"}, "America/Chicago") ==
               {~D[2027-03-01], ~T[10:30:00]}

      assert TodoistImport.parse_due(
               %{"date" => "2027-03-01T02:00:00.000000Z"},
               "America/Chicago"
             ) ==
               {~D[2027-02-28], ~T[20:00:00]}
    end
  end

  test "priority/1 inverts Todoist's numbering" do
    assert Enum.map([4, 3, 2, 1, nil], &TodoistImport.priority/1) == [1, 2, 3, 4, 4]
  end

  test "fetch/1 reports a rejected token" do
    Req.Test.stub(TodoistImport, fn conn -> Plug.Conn.send_resp(conn, 401, "") end)
    Application.put_env(:fantastodo, :todoist_req_options, plug: {Req.Test, TodoistImport})
    on_exit(fn -> Application.delete_env(:fantastodo, :todoist_req_options) end)

    assert {:error, "Todoist rejected the token" <> _} = TodoistImport.fetch("bad")
  end
end
