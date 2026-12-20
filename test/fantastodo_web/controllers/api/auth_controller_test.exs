defmodule FantastodoWeb.Api.AuthControllerTest do
  use FantastodoWeb.ConnCase, async: true

  import Fantastodo.AccountsFixtures

  alias Fantastodo.ApiAuth

  setup do
    %{user: user_fixture() |> set_password()}
  end

  test "lists sign-in providers", %{conn: conn} do
    assert %{"password" => true, "oidc" => nil} =
             conn |> get(~p"/api/auth/providers") |> json_response(200)
  end

  test "logs in with a password and uses the token", %{conn: conn, user: user} do
    body =
      conn
      |> post(~p"/api/auth/login", %{
        email: user.email,
        password: valid_user_password(),
        device_name: "Pixel"
      })
      |> json_response(201)

    assert %{"access_token" => access, "refresh_token" => _, "token_type" => "Bearer"} = body

    me = build_conn() |> put_req_header("authorization", "Bearer " <> access) |> get(~p"/api/me")
    assert %{"user" => %{"email" => email}} = json_response(me, 200)
    assert email == user.email
  end

  test "rejects a wrong password", %{conn: conn, user: user} do
    conn = post(conn, ~p"/api/auth/login", %{email: user.email, password: "nope nope nope"})
    assert %{"error" => %{"code" => "invalid_credentials"}} = json_response(conn, 401)
  end

  test "requires a token", %{conn: conn} do
    assert %{"error" => %{"code" => "unauthorized"}} =
             conn |> get(~p"/api/lists") |> json_response(401)

    conn =
      build_conn() |> put_req_header("authorization", "Bearer garbage") |> get(~p"/api/lists")

    assert json_response(conn, 401)
  end

  test "refresh rotates both tokens", %{conn: conn, user: user} do
    tokens = ApiAuth.create_session(user)

    body =
      conn
      |> post(~p"/api/auth/refresh", %{refresh_token: tokens.refresh_token})
      |> json_response(200)

    assert body["access_token"] != tokens.access_token

    # The old refresh token and access token stop working.
    assert build_conn()
           |> post(~p"/api/auth/refresh", %{refresh_token: tokens.refresh_token})
           |> json_response(401)

    assert ApiAuth.get_session_by_access_token(tokens.access_token) == nil
    assert ApiAuth.get_session_by_access_token(body["access_token"])
  end

  test "logout ends the session", %{user: user} do
    tokens = ApiAuth.create_session(user)

    build_conn()
    |> put_req_header("authorization", "Bearer " <> tokens.access_token)
    |> delete(~p"/api/auth/session")
    |> response(204)

    assert ApiAuth.get_session_by_access_token(tokens.access_token) == nil
  end

  describe "app SSO" do
    test "the mobile flow needs a code challenge", %{conn: conn} do
      conn = get(conn, ~p"/auth/oidc?client=mobile")
      assert response(conn, 400) =~ "code_challenge"
    end

    test "the callback hands a code to the app, redeemed with the verifier", %{user: user} do
      verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
      challenge = ApiAuth.pkce_s256(verifier)

      conn =
        build_conn()
        |> Plug.Test.init_test_session(oauth_client: "mobile", oauth_code_challenge: challenge)
        |> Phoenix.Controller.fetch_flash()
        |> assign(:ueberauth_auth, %{info: %{email: user.email}})
        |> FantastodoWeb.UserOauthController.callback(%{"provider" => "oidc"})

      "fantastodo://auth/callback?code=" <> code = redirected_to(conn)

      bad = build_conn() |> post(~p"/api/auth/sso/token", %{code: code, code_verifier: "wrong"})
      assert json_response(bad, 401)

      body =
        build_conn()
        |> post(~p"/api/auth/sso/token", %{code: code, code_verifier: verifier})
        |> json_response(201)

      assert ApiAuth.get_session_by_access_token(body["access_token"]).user_id == user.id

      # Single use.
      again =
        build_conn() |> post(~p"/api/auth/sso/token", %{code: code, code_verifier: verifier})

      assert json_response(again, 401)
    end
  end
end
