import Config

# Copy to config/dev.secret.exs (gitignored) and fill in to enable Google
# sign-in locally. Redirect URI: http://localhost:4000/auth/google/callback
config :ueberauth, Ueberauth.Strategy.Google.OAuth,
  client_id: "CLIENT_ID_HERE",
  client_secret: "SECRET_HERE"
