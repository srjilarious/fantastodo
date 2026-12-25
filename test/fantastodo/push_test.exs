defmodule Fantastodo.PushTest do
  use Fantastodo.DataCase, async: false

  import Fantastodo.AccountsFixtures

  alias Fantastodo.Push
  alias Fantastodo.Push.WebPush

  setup do
    {public, private} = WebPush.generate_keys()
    previous = Application.get_env(:fantastodo, :web_push)

    Application.put_env(:fantastodo, :web_push,
      public_key: public,
      private_key: private,
      subject: "mailto:test@example.com"
    )

    Application.put_env(:fantastodo, :push_req_options, plug: {Req.Test, Push})

    on_exit(fn ->
      Application.put_env(:fantastodo, :web_push, previous || [])
      Application.delete_env(:fantastodo, :push_req_options)
    end)

    %{scope: user_scope_fixture()}
  end

  # A browser's key pair and auth secret.
  defp browser_keys do
    {public, private} = :crypto.generate_key(:ecdh, :prime256v1)
    %{public: public, private: private, auth: :crypto.strong_rand_bytes(16)}
  end

  # RFC 8291 decryption, as the browser does it.
  defp decrypt(body, keys) do
    <<salt::binary-16, _rs::32, idlen::8, as_public::binary-size(idlen), rest::binary>> = body
    ciphertext = binary_part(rest, 0, byte_size(rest) - 16)
    tag = binary_part(rest, byte_size(rest) - 16, 16)

    hmac = &:crypto.mac(:hmac, :sha256, &1, &2)
    ecdh = :crypto.compute_key(:ecdh, as_public, keys.private, :prime256v1)

    ikm =
      hmac.(hmac.(keys.auth, ecdh), "WebPush: info" <> <<0>> <> keys.public <> as_public <> <<1>>)

    prk = hmac.(salt, ikm)
    cek = binary_part(hmac.(prk, "Content-Encoding: aes128gcm" <> <<0, 1>>), 0, 16)
    nonce = binary_part(hmac.(prk, "Content-Encoding: nonce" <> <<0, 1>>), 0, 12)

    padded = :crypto.crypto_one_time_aead(:aes_128_gcm, cek, nonce, ciphertext, "", tag, false)
    String.trim_trailing(padded, <<2>>)
  end

  test "encryption matches the RFC 8291 appendix A example" do
    d = &Base.url_decode64!(&1, padding: false)

    body =
      WebPush.encrypt(
        "When I grow up, I want to be a watermelon",
        d.(
          "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4"
        ),
        d.("BTBZMqHH6r4Tts7J_aSIgg"),
        d.(
          "BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8"
        ),
        d.("yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw"),
        d.("DGv6ra1nlYgDCS1FRnbzlw")
      )

    assert Base.url_encode64(body, padding: false) ==
             "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"
  end

  test "the VAPID token is a valid ES256 JWT for the endpoint's origin" do
    "vapid t=" <> rest = WebPush.vapid_header("https://fcm.googleapis.com/fcm/send/abc")
    [jwt, "k=" <> key] = String.split(rest, ", ")
    assert key == WebPush.public_key()

    [header, claims, signature] = String.split(jwt, ".")
    d = &Base.url_decode64!(&1, padding: false)
    assert %{"alg" => "ES256"} = Jason.decode!(d.(header))

    assert %{"aud" => "https://fcm.googleapis.com", "sub" => "mailto:test@example.com"} =
             Jason.decode!(d.(claims))

    <<r::unsigned-big-256, s::unsigned-big-256>> = d.(signature)
    der = :public_key.der_encode(:"ECDSA-Sig-Value", {:"ECDSA-Sig-Value", r, s})

    assert :crypto.verify(:ecdsa, :sha256, header <> "." <> claims, der, [
             d.(WebPush.public_key()),
             :prime256v1
           ])
  end

  test "encrypted payloads decrypt with the browser's keys" do
    keys = browser_keys()
    body = WebPush.encrypt("hello", keys.public, keys.auth)
    assert decrypt(body, keys) == "hello"
  end

  test "notify/2 posts to each subscription and drops gone ones", %{scope: scope} do
    keys = browser_keys()
    b64 = &Base.url_encode64(&1, padding: false)

    {:ok, _} =
      Push.subscribe_browser(scope, %{
        "endpoint" => "https://push.example.com/ok",
        "p256dh" => b64.(keys.public),
        "auth" => b64.(keys.auth)
      })

    {:ok, _} =
      Push.subscribe_browser(scope, %{
        "endpoint" => "https://push.example.com/gone",
        "p256dh" => b64.(keys.public),
        "auth" => b64.(keys.auth)
      })

    test_pid = self()

    Req.Test.stub(Push, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      [auth] = Plug.Conn.get_req_header(conn, "authorization")
      send(test_pid, {:pushed, conn.request_path, auth, decrypt(body, keys)})

      if conn.request_path == "/gone",
        do: Plug.Conn.send_resp(conn, 410, ""),
        else: Plug.Conn.send_resp(conn, 201, "")
    end)

    assert Push.notify(scope.user.id, %{"title" => "Hi"}) == 1

    assert_received {:pushed, "/ok", "vapid t=" <> _, ~s({"title":"Hi"})}
    assert_received {:pushed, "/gone", _, _}
    assert [%{endpoint: "https://push.example.com/ok"}] = Push.list_browser_subscriptions(scope)
  end

  test "the same endpoint is updated, not duplicated", %{scope: scope} do
    attrs = %{"endpoint" => "https://push.example.com/x", "p256dh" => "a", "auth" => "b"}
    {:ok, _} = Push.subscribe_browser(scope, attrs)
    {:ok, _} = Push.subscribe_browser(scope, %{attrs | "auth" => "c"})
    assert [%{auth: "c"}] = Push.list_browser_subscriptions(scope)
  end

  describe "phones" do
    test "UnifiedPush posts the JSON and drops endpoints that are gone", %{scope: scope} do
      {:ok, _} =
        Push.register_device(scope, %{
          provider: "unified_push",
          token: "https://ntfy.example.com/ok"
        })

      {:ok, _} =
        Push.register_device(scope, %{
          provider: "unified_push",
          token: "https://ntfy.example.com/gone"
        })

      test_pid = self()

      Req.Test.stub(Push, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:posted, conn.request_path, Jason.decode!(body)})
        status = if conn.request_path == "/gone", do: 410, else: 201
        Plug.Conn.send_resp(conn, status, "")
      end)

      assert Push.notify(scope.user.id, %{"title" => "Hi"}) == 1
      assert_received {:posted, "/ok", %{"title" => "Hi"}}
      assert [%{token: "https://ntfy.example.com/ok"}] = Push.list_devices(scope)
    end

    test "plain http UnifiedPush endpoints need UNIFIED_PUSH_ALLOW_HTTP", %{scope: scope} do
      attrs = %{provider: "unified_push", token: "http://192.168.1.5:8090/up123"}
      assert {:error, changeset} = Push.register_device(scope, attrs)
      assert %{token: ["must be an https URL"]} = errors_on(changeset)

      previous = Application.get_env(:fantastodo, Fantastodo.Push.UnifiedPush)
      Application.put_env(:fantastodo, Fantastodo.Push.UnifiedPush, allow_http: true)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:fantastodo, Fantastodo.Push.UnifiedPush, previous),
          else: Application.delete_env(:fantastodo, Fantastodo.Push.UnifiedPush)
      end)

      assert {:ok, _} = Push.register_device(scope, attrs)
    end

    test "FCM devices are skipped when Firebase isn't configured", %{scope: scope} do
      {:ok, _} = Push.register_device(scope, %{provider: "fcm", token: "abc"})
      assert Push.notify(scope.user.id, %{"title" => "Hi"}) == 0
      assert [_] = Push.list_devices(scope)
    end

    test "a token registered again moves to the new account", %{scope: scope} do
      other = Fantastodo.AccountsFixtures.user_scope_fixture()
      {:ok, _} = Push.register_device(scope, %{provider: "fcm", token: "shared-phone"})
      {:ok, _} = Push.register_device(other, %{provider: "fcm", token: "shared-phone"})
      assert Push.list_devices(scope) == []
      assert [_] = Push.list_devices(other)
    end

    test "FCM signs a service account JWT" do
      key = :public_key.generate_key({:rsa, 2048, 65537})
      pem = :public_key.pem_encode([:public_key.pem_entry_encode(:RSAPrivateKey, key)])
      account = %{"client_email" => "push@example.iam", "private_key" => pem}

      [header, claims, signature] =
        String.split(Fantastodo.Push.FCM.signed_jwt(account, 1000), ".")

      assert %{"alg" => "RS256"} = header |> Base.url_decode64!(padding: false) |> Jason.decode!()

      assert %{"iss" => "push@example.iam", "exp" => 4600} =
               claims |> Base.url_decode64!(padding: false) |> Jason.decode!()

      public = {:RSAPublicKey, elem(key, 2), elem(key, 3)}

      assert :public_key.verify(
               header <> "." <> claims,
               :sha256,
               Base.url_decode64!(signature, padding: false),
               public
             )
    end
  end
end
