defmodule Fantastodo.SharingTest do
  use Fantastodo.DataCase, async: true

  import Fantastodo.AccountsFixtures

  alias Fantastodo.{Sharing, Todos}
  alias Fantastodo.Todos.ForbiddenError

  @url_fun &__MODULE__.url/1
  def url({:list, id}), do: "http://test/lists/#{id}"
  def url({:invite, token}), do: "http://test/invites/#{token}"

  setup do
    owner = user_scope_fixture()
    member = user_scope_fixture()
    {:ok, home} = Todos.create_list(owner, %{name: "Home"})
    {:ok, chores} = Todos.create_list(owner, %{name: "Chores"}, home.id)
    %{owner: owner, member: member, home: home, chores: chores}
  end

  test "a share covers the list and its sub-lists", ctx do
    %{owner: owner, member: member, home: home, chores: chores} = ctx
    assert_raise Ecto.NoResultsError, fn -> Todos.get_list!(member, chores.id) end

    assert {:ok, :shared} = Sharing.share_list(owner, home, member.user.email, :edit, @url_fun)
    email_with_subject(~s(shared "Home"))

    assert Todos.get_list!(member, chores.id)

    assert [%{list: %{name: "Home"}, children: [%{list: %{name: "Chores"}}]}] =
             Todos.shared_tree(member)

    # Not part of the member's own tree.
    refute Enum.any?(Todos.list_tree(member), &(&1.list.id == home.id))

    {:ok, item} = Todos.create_item(member, chores, %{title: "Sweep"})
    assert Todos.get_item!(owner, item.id)
  end

  test "viewers can read but not change", ctx do
    %{owner: owner, member: member, home: home} = ctx
    {:ok, item} = Todos.create_item(owner, home, %{title: "Fix door"})
    {:ok, :shared} = Sharing.share_list(owner, home, member.user.email, :view, @url_fun)

    assert Todos.get_item!(member, item.id)
    assert Todos.role(member, home) == :view
    assert_raise ForbiddenError, fn -> Todos.set_status(member, item, :done) end
    assert_raise ForbiddenError, fn -> Todos.create_item(member, home, %{title: "X"}) end
  end

  test "editors can't change the list itself", ctx do
    %{owner: owner, member: member, home: home} = ctx
    {:ok, :shared} = Sharing.share_list(owner, home, member.user.email, :edit, @url_fun)
    assert_raise ForbiddenError, fn -> Todos.update_list(member, home, %{name: "Mine"}) end
    assert_raise ForbiddenError, fn -> Todos.delete_list(member, home) end
    assert_raise ForbiddenError, fn -> Sharing.list_sharing(member, home) end
  end

  test "sharing errors", %{owner: owner, home: home} do
    inbox = Todos.get_or_create_inbox(owner)
    assert {:error, :inbox} = Sharing.share_list(owner, inbox, "a@b.co", :edit, @url_fun)
    assert {:error, :self} = Sharing.share_list(owner, home, owner.user.email, :edit, @url_fun)
    assert {:error, :invalid_email} = Sharing.share_list(owner, home, "nope", :edit, @url_fun)
  end

  test "invites for unknown addresses are accepted with the emailed token", ctx do
    %{owner: owner, member: member, home: home} = ctx
    assert {:ok, :invited} = Sharing.share_list(owner, home, "new@example.com", :edit, @url_fun)

    email = email_with_subject(~s(invited you to "Home"))

    [token] = Regex.run(~r{/invites/(\S+)}, email.text_body, capture: :all_but_first)
    assert %{invites: [_]} = Sharing.list_sharing(owner, home)

    assert {:ok, %{id: list_id}} = Sharing.accept_invite(member, token)
    assert list_id == home.id
    assert Todos.role(member, home) == :edit
    # Single use.
    assert {:error, :invalid} = Sharing.accept_invite(member, token)
  end

  test "removing and leaving", ctx do
    %{owner: owner, member: member, home: home} = ctx
    {:ok, :shared} = Sharing.share_list(owner, home, member.user.email, :edit, @url_fun)
    %{shares: [share]} = Sharing.list_sharing(owner, home)

    {:ok, _} = Sharing.update_share_role(owner, share.id, :view)
    assert Todos.role(member, home) == :view

    :ok = Sharing.remove_share(owner, share.id)
    assert Todos.role(member, home) == nil

    {:ok, :shared} = Sharing.share_list(owner, home, member.user.email, :edit, @url_fun)
    :ok = Sharing.leave_list(member, home)
    assert Todos.shared_tree(member) == []
  end

  test "assigning items to members", ctx do
    %{owner: owner, member: member, home: home} = ctx
    {:ok, :shared} = Sharing.share_list(owner, home, member.user.email, :edit, @url_fun)
    {:ok, item} = Todos.create_item(owner, home, %{title: "Mow", due_date: Date.utc_today()})

    assert [%{role: :owner}, %{role: :edit}] = Todos.list_members(owner, home)

    {:ok, item} = Todos.assign_item(owner, item, member.user.id)
    assert item.assignee_id == member.user.id
    assert [%{title: "Mow"}] = Todos.assigned_items(member)

    # Assigned items show in the assignee's agenda, not the owner's.
    far = Date.add(Date.utc_today(), 2)
    assert Enum.map(Todos.due_items(member, nil, far), & &1.title) == ["Mow"]
    assert Todos.due_items(owner, nil, far) == []

    stranger = user_scope_fixture()

    assert_raise ForbiddenError, fn ->
      Todos.assign_item(owner, item, stranger.user.id)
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
