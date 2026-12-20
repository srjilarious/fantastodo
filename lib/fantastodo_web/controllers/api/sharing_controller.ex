defmodule FantastodoWeb.Api.SharingController do
  @moduledoc "List sharing (owner only, except leaving)."
  use FantastodoWeb, :controller

  alias Fantastodo.Accounts.User
  alias Fantastodo.{Sharing, Todos}

  action_fallback FantastodoWeb.Api.FallbackController

  def show(conn, %{"list_id" => list_id}) do
    scope = conn.assigns.current_scope
    sharing = Sharing.list_sharing(scope, Todos.get_list!(scope, list_id))

    json(conn, %{
      shares:
        Enum.map(sharing.shares, fn share ->
          %{
            id: share.id,
            role: share.role,
            user: %{
              id: share.user.id,
              email: share.user.email,
              display_name: User.display_name(share.user)
            }
          }
        end),
      invites: Enum.map(sharing.invites, &%{id: &1.id, email: &1.email, role: &1.role}),
      contacts: Sharing.contacts(scope)
    })
  end

  @doc "Shares with `email` as `role` (edit or view). Unknown addresses get an invite email."
  def create(conn, %{"list_id" => list_id, "email" => email} = params) when is_binary(email) do
    scope = conn.assigns.current_scope
    list = Todos.get_list!(scope, list_id)

    url_fun = fn
      {:list, id} -> url(~p"/lists/#{id}")
      {:invite, token} -> url(~p"/invites/#{token}")
    end

    with {:ok, result} <- Sharing.share_list(scope, list, email, role(params["role"]), url_fun) do
      conn |> put_status(:created) |> json(%{result: result})
    end
  end

  def update(conn, %{"id" => id} = params) do
    with {:ok, _} <-
           Sharing.update_share_role(conn.assigns.current_scope, id, role(params["role"])) do
      send_resp(conn, :no_content, "")
    end
  end

  def delete(conn, %{"id" => id}) do
    :ok = Sharing.remove_share(conn.assigns.current_scope, id)
    send_resp(conn, :no_content, "")
  end

  def revoke_invite(conn, %{"id" => id}) do
    :ok = Sharing.revoke_invite(conn.assigns.current_scope, id)
    send_resp(conn, :no_content, "")
  end

  defp role("view"), do: :view
  defp role(_), do: :edit
end
