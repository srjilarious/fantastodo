import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/fantastodo start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :fantastodo, FantastodoWeb.Endpoint, server: true
end

config :fantastodo, FantastodoWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :fantastodo, FantastodoWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/fantastodo_web/router\.ex$"E,
        ~r"lib/fantastodo_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

# OpenID Connect sign-in (Authentik, Keycloak, Pocket ID...), in any env.
# Leave OIDC_CLIENT_ID unset to hide the button. See docs/self-hosting.md.
if oidc_client_id = System.get_env("OIDC_CLIENT_ID") do
  config :ueberauth, Ueberauth.Strategy.OIDC.OAuth,
    issuer: System.get_env("OIDC_ISSUER"),
    client_id: oidc_client_id,
    client_secret: System.get_env("OIDC_CLIENT_SECRET"),
    provider_name: System.get_env("OIDC_PROVIDER_NAME") || "SSO"
end

# Browser push (Web Push). Generate keys with `mix fantastodo.gen.vapid`
# (or `bin/fantastodo eval "Fantastodo.Release.gen_vapid()"` in a release).
# Android push through Firebase (the JSON of a service account key, or a
# path to the file).
fcm_json =
  System.get_env("FCM_SERVICE_ACCOUNT_JSON") ||
    ((path = System.get_env("FCM_SERVICE_ACCOUNT_FILE")) && File.read!(path))

if fcm_json do
  config :fantastodo, Fantastodo.Push.FCM, service_account: JSON.decode!(fcm_json)
end

# Bearer tokens for UnifiedPush servers that need them: "host=token,host2=token2".
if up_tokens = System.get_env("UNIFIED_PUSH_AUTH_TOKENS") do
  tokens =
    for pair <- String.split(up_tokens, ",", trim: true), into: %{} do
      [host, token] = String.split(String.trim(pair), "=", parts: 2)
      {host, token}
    end

  config :fantastodo, Fantastodo.Push.UnifiedPush, auth_tokens: tokens
end

# Accept plain-http UnifiedPush endpoints, e.g. an ntfy server on your LAN.
if System.get_env("UNIFIED_PUSH_ALLOW_HTTP") in ~w(true 1) do
  config :fantastodo, Fantastodo.Push.UnifiedPush, allow_http: true
end

if vapid_public = System.get_env("VAPID_PUBLIC_KEY") do
  config :fantastodo, :web_push,
    public_key: vapid_public,
    private_key: System.get_env("VAPID_PRIVATE_KEY"),
    subject: System.get_env("VAPID_SUBJECT") || "mailto:admin@localhost"
end

# ALLOW_REGISTRATION=false turns off sign-up with a password, magic link or
# Google. OIDC sign-in still creates accounts, since the identity provider
# decides who gets in.
if registration = System.get_env("ALLOW_REGISTRATION") do
  config :fantastodo, :allow_registration, registration not in ~w(false 0 no)
end

# OIDC_ONLY=true hides the password and magic link forms on the login page.
if oidc_only = System.get_env("OIDC_ONLY") do
  config :fantastodo, :oidc_only, oidc_only in ~w(true 1 yes)
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :fantastodo, Fantastodo.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  config :fantastodo, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :fantastodo, FantastodoWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :fantastodo, FantastodoWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :fantastodo, FantastodoWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Mailer
  #
  # Email (magic links, confirmations, share invites) goes out through
  # Postmark once POSTMARK_API_KEY is set. Until then the Local adapter from
  # config.exs stays in place and nothing is sent. The Swoosh API client
  # (Req) is configured in config/prod.exs.
  # Email: Postmark if POSTMARK_API_KEY is set, otherwise SMTP if SMTP_HOST
  # is set. With neither, email (magic links, invites) is disabled.
  cond do
    postmark_api_key = System.get_env("POSTMARK_API_KEY") ->
      config :fantastodo, Fantastodo.Mailer,
        adapter: Swoosh.Adapters.Postmark,
        api_key: postmark_api_key

    smtp_host = System.get_env("SMTP_HOST") ->
      config :fantastodo, Fantastodo.Mailer,
        adapter: Swoosh.Adapters.SMTP,
        relay: smtp_host,
        port: String.to_integer(System.get_env("SMTP_PORT") || "587"),
        username: System.get_env("SMTP_USERNAME"),
        password: System.get_env("SMTP_PASSWORD"),
        ssl: System.get_env("SMTP_SSL") in ~w(true 1),
        tls: :if_available,
        auth: if(System.get_env("SMTP_USERNAME"), do: :always, else: :never),
        retries: 2

    true ->
      :ok
  end

  if mail_from_address = System.get_env("MAIL_FROM_ADDRESS") do
    config :fantastodo, :mail_from, {"Fantastodo", mail_from_address}
  end

  if mail_reply_to = System.get_env("MAIL_REPLY_TO") do
    config :fantastodo, :mail_reply_to, mail_reply_to
  end

  # Google sign-in. Leave unset to hide the "Sign in with Google" button.
  config :ueberauth, Ueberauth.Strategy.Google.OAuth,
    client_id: System.get_env("GOOGLE_CLIENT_ID") || "",
    client_secret: System.get_env("GOOGLE_CLIENT_SECRET") || ""
end
