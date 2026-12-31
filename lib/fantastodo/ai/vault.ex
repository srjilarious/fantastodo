defmodule Fantastodo.Ai.Vault do
  @moduledoc """
  Encrypts users' LLM API keys at rest with AES-256-GCM. The key is derived
  from the endpoint's `secret_key_base`, so a self-hosted server needs no
  extra setting; changing `SECRET_KEY_BASE` makes saved API keys unreadable
  and users have to enter them again.

  Stored form: `<<nonce::12 bytes, tag::16 bytes, ciphertext::binary>>`.
  """

  @aad "fantastodo ai api key"

  @doc "Encrypts a plaintext API key."
  def encrypt(plaintext) when is_binary(plaintext) do
    nonce = :crypto.strong_rand_bytes(12)

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key(), nonce, plaintext, @aad, true)

    nonce <> tag <> ciphertext
  end

  @doc "Decrypts a stored key. Returns `{:ok, plaintext}` or `:error`."
  def decrypt(<<nonce::binary-12, tag::binary-16, ciphertext::binary>>) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key(), nonce, ciphertext, @aad, tag, false) do
      plaintext when is_binary(plaintext) -> {:ok, plaintext}
      :error -> :error
    end
  end

  def decrypt(_), do: :error

  defp key do
    secret = FantastodoWeb.Endpoint.config(:secret_key_base)
    Plug.Crypto.KeyGenerator.generate(secret, "fantastodo ai api key", length: 32)
  end
end
