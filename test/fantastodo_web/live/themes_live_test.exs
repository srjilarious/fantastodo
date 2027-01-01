defmodule FantastodoWeb.ThemesLiveTest do
  use FantastodoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Fantastodo.Accounts

  setup :register_and_log_in_user

  test "picking themes saves them and tells the page", %{conn: conn, scope: scope} do
    {:ok, view, html} = live(conn, ~p"/settings")
    assert html =~ ~s(data-dark-theme="dark")
    assert has_element?(view, "#user_dark_theme-gruvbox-dark")

    view
    |> form("#preferences-form", %{
      user: %{light_theme: "solarized-light", dark_theme: "gruvbox-dark"}
    })
    |> render_submit()

    assert_push_event(view, "theme-pair", %{light: "solarized-light", dark: "gruvbox-dark"})
    user = Accounts.get_user!(scope.user.id)
    assert {user.light_theme, user.dark_theme} == {"solarized-light", "gruvbox-dark"}

    {:ok, _view, html} = live(conn, ~p"/")
    assert html =~ ~s(data-dark-theme="gruvbox-dark")
  end

  test "a dark theme can't be used as the light one", %{scope: scope} do
    assert {:error, changeset} =
             Accounts.update_user_preferences(scope.user, %{light_theme: "cobalt"})

    assert %{light_theme: [_]} = Fantastodo.DataCase.errors_on(changeset)
  end
end
