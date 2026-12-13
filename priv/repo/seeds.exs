# Dev seed data: `mix run priv/repo/seeds.exs` (also run by `mix ecto.setup`).
#
# Creates alice@example.com / password1234 with a few lists to click around.
# Safe to run again: it does nothing if alice already exists.

alias Fantastodo.{Accounts, Repo, Todos}
alias Fantastodo.Accounts.{Scope, User}

if Accounts.get_user_by_email("alice@example.com") do
  IO.puts("Seed user already exists, skipping.")
else
  {:ok, user} = Accounts.register_user(%{email: "alice@example.com"})

  user =
    user
    |> User.password_changeset(%{password: "password1234"})
    |> User.confirm_changeset()
    |> Repo.update!()

  {:ok, user} =
    Accounts.update_user_preferences(user, %{display_name: "Alice", timezone: "America/Chicago"})

  scope = Scope.for_user(user)
  today = Date.utc_today()

  inbox = Todos.get_or_create_inbox(scope)

  {:ok, _} =
    Todos.create_item(scope, inbox, %{
      title: "Call Joe about the thing",
      due_date: today,
      priority: 1
    })

  {:ok, _} = Todos.create_item(scope, inbox, %{title: "Look into new running shoes"})

  {:ok, home} = Todos.create_list(scope, %{name: "Home"})
  {:ok, chores} = Todos.create_list(scope, %{name: "Chores"}, home.id)

  {:ok, _} =
    Todos.create_item(scope, chores, %{
      title: "Replace furnace filter",
      due_date: Date.add(today, 3)
    })

  {:ok, _} =
    Todos.create_item(scope, chores, %{
      title: "Clean gutters",
      priority: 2,
      due_date: Date.add(today, -2)
    })

  {:ok, groceries} = Todos.create_list(scope, %{name: "Groceries", kind: :shopping})
  {:ok, costco} = Todos.create_section(scope, groceries, %{name: "Costco"})
  {:ok, heb} = Todos.create_section(scope, groceries, %{name: "H-E-B"})
  {:ok, _} = Todos.create_item(scope, groceries, %{title: "Milk", quantity: 2}, costco.id)
  {:ok, _} = Todos.create_item(scope, groceries, %{title: "Paper towels"}, costco.id)
  {:ok, _} = Todos.create_item(scope, groceries, %{title: "Tortillas"}, heb.id)
  {:ok, _} = Todos.create_item(scope, groceries, %{title: "Avocados", quantity: 4}, heb.id)

  # Past items, bought a few times each, so "Past items" has an order.
  for {title, times, section} <- [
        {"Eggs", 8, costco},
        {"Chicken breast", 6, costco},
        {"Coffee beans", 3, costco},
        {"Bananas", 5, heb},
        {"Cilantro", 1, heb}
      ] do
    {:ok, item} = Todos.create_item(scope, groceries, %{title: title}, section.id)
    {:ok, item} = Todos.set_status(scope, item, :done)

    Enum.each(2..times//1, fn _ ->
      {:ok, item} = Todos.add_back(scope, item)
      {:ok, _} = Todos.set_status(scope, item, :done)
    end)
  end

  {:ok, packing} = Todos.create_list(scope, %{name: "Packing", kind: :checklist})

  for title <- ["Passport", "Chargers", "Toothbrush"],
      do: Todos.create_item(scope, packing, %{title: title})

  {:ok, work} = Todos.create_list(scope, %{name: "Work"})

  {:ok, item} =
    Todos.create_item(scope, work, %{
      title: "Write the Q1 plan",
      priority: 2,
      body: "- goals\n- staffing\n- **risks**"
    })

  {:ok, _} = Todos.set_status(scope, item, :in_progress)
  {:ok, item} = Todos.create_item(scope, work, %{title: "Waiting on legal review", priority: 3})
  {:ok, _} = Todos.set_status(scope, item, :blocked)

  {:ok, notes} = Todos.create_list(scope, %{name: "Notes", kind: :notes})

  {:ok, _} =
    Todos.create_item(scope, notes, %{
      title: "Gift ideas",
      body: "Mom: garden tools\nDad: that history book"
    })

  IO.puts("Seeded alice@example.com / password1234")
end
