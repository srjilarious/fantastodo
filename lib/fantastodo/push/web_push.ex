defmodule Fantastodo.Push.WebPush do
  @moduledoc """
  Sends Web Push messages to browsers: payload encryption from RFC 8291
  (`aes128gcm`) and VAPID authentication from RFC 8292, using only
  `:crypto`.

  Keys come from config (`VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`,
  `VAPID_SUBJECT`); generate a pair with `mix fantastodo.gen.vapid`. Without
  them, browser push is turned off.
  """

  alias Fantastodo.Push.Subscription

  @record_size 4096

  def config, do: Application.get_env(:fantastodo, :web_push, [])

  @doc "Whether VAPID keys are configured."
  def enabled?,
    do: config()[:public_key] not in [nil, ""] and config()[:private_key] not in [nil, ""]

  @doc "The public key browsers pass to `PushManager.subscribe` (base64url)."
  def public_key, do: config()[:public_key]

  @doc "Generates a VAPID key pair: `{public_b64url, private_b64url}`."
  def generate_keys do
    {public, private} = :crypto.generate_key(:ecdh, :prime256v1)
    {b64(public), b64(private)}
  end

  @doc """
  Encrypts `payload` (binary) and posts it to the subscription's endpoint.

  Returns `:ok`, `{:error, :gone}` when the browser has dropped the
  subscription (it should then be deleted), or `{:error, reason}`.
  """
  def send(%Subscription{} = sub, payload) when is_binary(payload) do
    body = encrypt(payload, unb64(sub.p256dh), unb64(sub.auth))

    headers = [
      {"content-encoding", "aes128gcm"},
      {"content-type", "application/octet-stream"},
      {"ttl", "86400"},
      {"urgency", "high"},
      {"authorization", vapid_header(sub.endpoint)}
    ]

    options =
      [url: sub.endpoint, headers: headers, body: body, retry: false]
      |> Keyword.merge(Application.get_env(:fantastodo, :push_req_options, []))

    case Req.post(options) do
      {:ok, %Req.Response{status: status}} when status in 200..299 -> :ok
      {:ok, %Req.Response{status: status}} when status in [404, 410] -> {:error, :gone}
      {:ok, %Req.Response{status: status, body: body}} -> {:error, {status, body}}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  RFC 8291 encryption: one record, with a fresh ephemeral key and salt.
  `ua_public` is the browser's 65-byte P-256 key, `auth_secret` its 16-byte
  secret.
  """
  def encrypt(payload, ua_public, auth_secret) do
    {as_public, as_private} = :crypto.generate_key(:ecdh, :prime256v1)
    salt = :crypto.strong_rand_bytes(16)
    encrypt(payload, ua_public, auth_secret, as_public, as_private, salt)
  end

  @doc false
  def encrypt(payload, ua_public, auth_secret, as_public, as_private, salt) do
    ecdh_secret = :crypto.compute_key(:ecdh, ua_public, as_private, :prime256v1)

    prk_key = hmac(auth_secret, ecdh_secret)
    key_info = "WebPush: info" <> <<0>> <> ua_public <> as_public
    ikm = hmac(prk_key, key_info <> <<1>>)

    prk = hmac(salt, ikm)
    cek = binary_part(hmac(prk, "Content-Encoding: aes128gcm" <> <<0, 1>>), 0, 16)
    nonce = binary_part(hmac(prk, "Content-Encoding: nonce" <> <<0, 1>>), 0, 12)

    # 0x02 marks the last (and only) record.
    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_128_gcm, cek, nonce, payload <> <<2>>, "", true)

    salt <> <<@record_size::32, byte_size(as_public)::8>> <> as_public <> ciphertext <> tag
  end

  @doc "The VAPID `Authorization` header for an endpoint."
  def vapid_header(endpoint) do
    uri = URI.parse(endpoint)
    audience = "#{uri.scheme}://#{uri.host}" <> port_suffix(uri)

    claims = %{
      "aud" => audience,
      "exp" => System.system_time(:second) + 12 * 3600,
      "sub" => config()[:subject] || "mailto:admin@localhost"
    }

    "vapid t=#{jwt(claims)}, k=#{public_key()}"
  end

  defp port_suffix(%URI{scheme: "https", port: 443}), do: ""
  defp port_suffix(%URI{scheme: "http", port: 80}), do: ""
  defp port_suffix(%URI{port: port}), do: ":#{port}"

  # An ES256 JWT signed with the VAPID private key.
  defp jwt(claims) do
    header = b64(Jason.encode!(%{"typ" => "JWT", "alg" => "ES256"}))
    body = b64(Jason.encode!(claims))
    signing_input = header <> "." <> body

    der =
      :crypto.sign(:ecdsa, :sha256, signing_input, [unb64(config()[:private_key]), :prime256v1])

    {:"ECDSA-Sig-Value", r, s} = :public_key.der_decode(:"ECDSA-Sig-Value", der)

    signing_input <> "." <> b64(<<r::unsigned-big-256, s::unsigned-big-256>>)
  end

  defp hmac(key, data), do: :crypto.mac(:hmac, :sha256, key, data)

  defp b64(data), do: Base.url_encode64(data, padding: false)

  @doc false
  def unb64(text) do
    text =
      text |> String.replace("+", "-") |> String.replace("/", "_") |> String.trim_trailing("=")

    Base.url_decode64!(text, padding: false)
  end
end
