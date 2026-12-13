defmodule Ueberauth.Strategy.OIDC.OAuth do
  @moduledoc """
  OAuth2 client for a generic OpenID Connect provider.

  Configured in config/runtime.exs from:

    OIDC_ISSUER         e.g. https://auth.example.com/application/o/fantastodo/
    OIDC_CLIENT_ID
    OIDC_CLIENT_SECRET
    OIDC_PROVIDER_NAME  button label, e.g. "Authentik" (default "SSO")

  The authorize, token and userinfo endpoints are read once from
  `<issuer>/.well-known/openid-configuration` and cached.
  """
  use OAuth2.Strategy

  def config, do: Application.get_env(:ueberauth, __MODULE__, [])

  def enabled?, do: config()[:client_id] not in [nil, ""] and config()[:issuer] not in [nil, ""]

  def provider_name, do: config()[:provider_name] || "SSO"

  def client(opts \\ []) do
    discovery = discovery!()

    [
      strategy: __MODULE__,
      client_id: config()[:client_id],
      client_secret: config()[:client_secret],
      authorize_url: discovery["authorization_endpoint"],
      token_url: discovery["token_endpoint"]
    ]
    |> Keyword.merge(opts)
    |> OAuth2.Client.new()
    |> OAuth2.Client.put_serializer("application/json", Ueberauth.json_library())
  end

  def authorize_url!(params, opts) do
    opts |> client() |> OAuth2.Client.authorize_url!(params)
  end

  def get(token, url) do
    [token: token] |> client() |> OAuth2.Client.get(url)
  end

  def get_access_token(params, opts) do
    case opts |> client() |> OAuth2.Client.get_token(params) do
      {:ok, %OAuth2.Client{token: %{access_token: nil} = token}} ->
        {:error,
         {token.other_params["error"] || "token", token.other_params["error_description"] || ""}}

      {:ok, %OAuth2.Client{token: token}} ->
        {:ok, token}

      {:error, %OAuth2.Response{body: %{"error" => error} = body}} ->
        {:error, {error, body["error_description"] || ""}}

      {:error, %OAuth2.Response{status_code: status}} ->
        {:error, {"token", "status #{status}"}}

      {:error, %OAuth2.Error{reason: reason}} ->
        {:error, {"token", inspect(reason)}}
    end
  end

  def userinfo_url, do: discovery!()["userinfo_endpoint"]

  @doc """
  The issuer's discovery document, fetched on first use and kept in
  `:persistent_term` until the node restarts.
  """
  def discovery! do
    issuer = config()[:issuer]
    key = {__MODULE__, :discovery, issuer}

    case :persistent_term.get(key, nil) do
      nil ->
        url = String.trim_trailing(issuer, "/") <> "/.well-known/openid-configuration"
        doc = Req.get!(url, retry: false).body
        :persistent_term.put(key, doc)
        doc

      doc ->
        doc
    end
  end

  # OAuth2.Strategy callbacks

  def authorize_url(client, params) do
    OAuth2.Strategy.AuthCode.authorize_url(client, params)
  end

  def get_token(client, params, headers) do
    client
    |> put_param("client_secret", client.client_secret)
    |> put_header("Accept", "application/json")
    |> OAuth2.Strategy.AuthCode.get_token(params, headers)
  end
end
