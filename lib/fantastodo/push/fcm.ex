defmodule Fantastodo.Push.FCM do
  @moduledoc """
  Android push through Firebase Cloud Messaging (HTTP v1 API).

  Configure with a Firebase service account (Project settings > Service
  accounts > Generate new private key) in `FCM_SERVICE_ACCOUNT_JSON`, which
  config/runtime.exs puts at:

      config :fantastodo, Fantastodo.Push.FCM, service_account: %{"project_id" => ..., ...}

  Messages are data-only with high priority so the app wakes and draws the
  notification itself. The payload travels as one JSON string under
  `data.payload` because FCM data values must be strings.
  """
  @token_url "https://oauth2.googleapis.com/token"
  @scope "https://www.googleapis.com/auth/firebase.messaging"
  @token_cache_key {__MODULE__, :access_token}

  def enabled?, do: match?({:ok, _}, service_account())

  @doc "Sends `payload` (a JSON string) to a registration token. `:ok`, `{:error, :gone}` or `{:error, reason}`."
  def send(registration_token, payload) when is_binary(payload) do
    with {:ok, account} <- service_account(),
         {:ok, access_token} <- access_token(account) do
      url = "https://fcm.googleapis.com/v1/projects/#{account["project_id"]}/messages:send"

      body = %{
        message: %{
          token: registration_token,
          data: %{"payload" => payload},
          android: %{priority: "HIGH", ttl: "86400s"}
        }
      }

      case Req.post(url, req_options(json: body, auth: {:bearer, access_token})) do
        {:ok, %Req.Response{status: 200}} -> :ok
        {:ok, %Req.Response{status: status, body: body}} -> error(status, body)
        {:error, reason} -> {:error, reason}
      end
    end
  end

  # FCM answers 404 UNREGISTERED for uninstalled apps, and 400
  # INVALID_ARGUMENT about the token for garbage tokens.
  defp error(404, _body), do: {:error, :gone}

  defp error(400, %{"error" => %{"status" => "INVALID_ARGUMENT", "message" => message}} = body) do
    if String.contains?(message, "registration token"),
      do: {:error, :gone},
      else: {:error, {400, body}}
  end

  defp error(status, body), do: {:error, {status, body}}

  ## OAuth access token, cached until shortly before it expires

  defp access_token(account) do
    now = System.system_time(:second)

    case :persistent_term.get(@token_cache_key, nil) do
      {token, expires_at} when expires_at > now + 60 -> {:ok, token}
      _ -> fetch_access_token(account, now)
    end
  end

  defp fetch_access_token(account, now) do
    form = [
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: signed_jwt(account, now)
    ]

    case Req.post(@token_url, req_options(form: form)) do
      {:ok, %Req.Response{status: 200, body: %{"access_token" => token, "expires_in" => ttl}}} ->
        :persistent_term.put(@token_cache_key, {token, now + ttl})
        {:ok, token}

      {:ok, %Req.Response{status: status, body: body}} ->
        {:error, {:oauth, status, body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc false
  # A service account JWT (RS256), per Google's server-to-server OAuth docs.
  def signed_jwt(account, now) do
    header = %{"alg" => "RS256", "typ" => "JWT"}

    claims = %{
      "iss" => account["client_email"],
      "scope" => @scope,
      "aud" => @token_url,
      "iat" => now,
      "exp" => now + 3600
    }

    signing_input = segment(header) <> "." <> segment(claims)
    [pem_entry | _] = :public_key.pem_decode(account["private_key"])
    private_key = :public_key.pem_entry_decode(pem_entry)
    signature = :public_key.sign(signing_input, :sha256, private_key)
    signing_input <> "." <> Base.url_encode64(signature, padding: false)
  end

  defp segment(map), do: map |> Jason.encode!() |> Base.url_encode64(padding: false)

  defp service_account do
    case Application.get_env(:fantastodo, __MODULE__, [])[:service_account] do
      %{"project_id" => _, "client_email" => _, "private_key" => _} = account -> {:ok, account}
      _ -> {:error, :fcm_not_configured}
    end
  end

  defp req_options(options) do
    Keyword.merge(
      [retry: false, receive_timeout: 10_000],
      Keyword.merge(options, Application.get_env(:fantastodo, :push_req_options, []))
    )
  end
end
