# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :fantastodo, :scopes,
  user: [
    default: true,
    module: Fantastodo.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:user, :id],
    schema_key: :user_id,
    schema_type: :binary_id,
    schema_table: :users,
    test_data_fixture: Fantastodo.AccountsFixtures,
    test_setup_helper: :register_and_log_in_user
  ]

config :fantastodo,
  ecto_repos: [Fantastodo.Repo],
  generators: [timestamp_type: :utc_datetime, binary_id: true]

# Configure the endpoint
config :fantastodo, FantastodoWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: FantastodoWeb.ErrorHTML, json: FantastodoWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Fantastodo.PubSub,
  live_view: [signing_salt: "CyNdCMZR"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :fantastodo, Fantastodo.Mailer, adapter: Swoosh.Adapters.Local

# Sender for account email (magic links, confirmations, share invites).
# Overridable in prod with MAIL_FROM_ADDRESS / MAIL_REPLY_TO.
config :fantastodo, :mail_from, {"Fantastodo", "noreply@fantastodo.fly.dev"}
config :fantastodo, :mail_reply_to, nil

config :fantastodo, allow_registration: true, oidc_only: false

# Background jobs: reminders (M2) and other scheduled work.
config :fantastodo, Oban,
  engine: Oban.Engines.Basic,
  repo: Fantastodo.Repo,
  queues: [default: 10, reminders: 10, ai: 5],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 7 * 24 * 60 * 60},
    {Oban.Plugins.Cron, crontab: [{"* * * * *", Fantastodo.Reminders.SweepWorker}]}
  ]

# Full IANA timezone data so due dates can be read in each user's timezone.
config :elixir, :time_zone_database, Tzdata.TimeZoneDatabase

# Google sign-in. Credentials come from config/dev.secret.exs locally and
# from GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET in prod; the "Sign in with
# Google" button only shows when a client id is configured.
config :ueberauth, Ueberauth,
  providers: [
    google: {Ueberauth.Strategy.Google, [default_scope: "email profile"]},
    oidc: {Ueberauth.Strategy.OIDC, []}
  ]

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  fantastodo: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  fantastodo: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
