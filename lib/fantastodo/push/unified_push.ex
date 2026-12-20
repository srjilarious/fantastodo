defmodule Fantastodo.Push.UnifiedPush do
  @moduledoc """
  UnifiedPush delivery: a plain HTTPS POST of the JSON payload to the
  endpoint URL the phone's distributor app (ntfy, NextPush...) handed out.
  No Google services needed, which suits self-hosters.

  The payload is not encrypted, so the push server can read it. That is
  fine for a self-hosted ntfy.

  Optional, for push servers that refuse anonymous posts (an ntfy with
  `auth-default-access: deny-all`), bearer tokens keyed by host:

      config :fantastodo, Fantastodo.Push.UnifiedPush, auth_tokens: %{"ntfy.example.com" => "tk_..."}
  """

  def send(endpoint, payload) when is_binary(payload) do
    options =
      [
        url: endpoint,
        body: payload,
        headers: headers(endpoint),
        retry: false,
        receive_timeout: 10_000
      ]
      |> Keyword.merge(Application.get_env(:fantastodo, :push_req_options, []))

    case Req.post(options) do
      {:ok, %Req.Response{status: status}} when status in 200..299 -> :ok
      {:ok, %Req.Response{status: status}} when status in [404, 410] -> {:error, :gone}
      {:ok, %Req.Response{status: status}} -> {:error, {:http, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp headers(endpoint) do
    base = [{"content-type", "application/json"}, {"ttl", "86400"}, {"urgency", "high"}]
    tokens = Application.get_env(:fantastodo, __MODULE__, [])[:auth_tokens] || %{}

    case Map.get(tokens, URI.parse(endpoint).host) do
      nil -> base
      token -> [{"authorization", "Bearer " <> token} | base]
    end
  end
end
