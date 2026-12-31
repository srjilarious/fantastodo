defmodule FantastodoWeb.Router do
  use FantastodoWeb, :router

  import FantastodoWeb.UserAuth
  import FantastodoWeb.ApiAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {FantastodoWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :fetch_api_scope
  end

  pipeline :require_api_scope_pipeline do
    plug :require_api_scope
  end

  ## JSON API for the apps (see docs/api.md)

  scope "/api", FantastodoWeb.Api do
    pipe_through :api

    get "/auth/providers", AuthController, :providers
    post "/auth/login", AuthController, :login
    post "/auth/refresh", AuthController, :refresh
    post "/auth/sso/token", AuthController, :sso_token
  end

  scope "/api", FantastodoWeb.Api do
    pipe_through [:api, :require_api_scope_pipeline]

    delete "/auth/session", AuthController, :logout

    get "/me", MeController, :show
    patch "/me", MeController, :update

    get "/lists", ListController, :index
    post "/lists", ListController, :create
    get "/lists/:id", ListController, :show
    patch "/lists/:id", ListController, :update
    delete "/lists/:id", ListController, :delete
    post "/lists/:id/move", ListController, :move
    post "/lists/:id/reset", ListController, :reset
    post "/lists/:id/leave", ListController, :leave

    post "/lists/:list_id/sections", SectionController, :create
    patch "/sections/:id", SectionController, :update
    delete "/sections/:id", SectionController, :delete
    post "/sections/:id/move", SectionController, :move

    post "/lists/:list_id/items", ItemController, :create
    post "/quick_add", ItemController, :quick_add
    get "/items/:id", ItemController, :show
    patch "/items/:id", ItemController, :update
    delete "/items/:id", ItemController, :delete
    post "/items/:id/status", ItemController, :status
    post "/items/:id/move", ItemController, :move
    post "/items/:id/assign", ItemController, :assign
    post "/items/:id/add_back", ItemController, :add_back
    post "/items/:id/sort", ItemController, :sort

    post "/items/:item_id/reminders", ReminderController, :create
    delete "/reminders/:id", ReminderController, :delete

    get "/today", AgendaController, :today
    get "/upcoming", AgendaController, :upcoming
    get "/search", AgendaController, :search
    get "/assigned", AgendaController, :assigned

    get "/lists/:list_id/sharing", SharingController, :show
    post "/lists/:list_id/sharing", SharingController, :create
    patch "/shares/:id", SharingController, :update
    delete "/shares/:id", SharingController, :delete
    delete "/invites/:id", SharingController, :revoke_invite

    get "/devices", DeviceController, :index
    post "/devices", DeviceController, :create
    delete "/devices", DeviceController, :delete
    post "/devices/test", DeviceController, :test
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:fantastodo, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: FantastodoWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  ## Authentication routes

  scope "/", FantastodoWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [{FantastodoWeb.UserAuth, :require_authenticated}] do
      live "/users/settings", UserLive.Settings, :edit
      live "/users/settings/confirm-email/:token", UserLive.Settings, :confirm_email

      live "/", ListLive, :inbox
      live "/lists/:id", ListLive, :show
      live "/lists/:id/items/:item_id", ListLive, :item
      live "/today", ListLive, :today
      live "/upcoming", ListLive, :upcoming
      live "/search", ListLive, :search
      live "/assigned", ListLive, :assigned
      live "/invites/:token", InviteLive
      live "/import", ImportLive
      live "/settings", PreferencesLive
    end

    post "/users/update-password", UserSessionController, :update_password
  end

  scope "/", FantastodoWeb do
    pipe_through [:browser]

    live_session :current_user,
      on_mount: [{FantastodoWeb.UserAuth, :mount_current_scope}] do
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
      live "/users/log-in/:token", UserLive.Confirmation, :new
    end

    post "/users/log-in", UserSessionController, :create
    delete "/users/log-out", UserSessionController, :delete

    # Google sign-in (Ueberauth). The controller redirects signed-in users itself.
    get "/auth/:provider", UserOauthController, :request
    get "/auth/:provider/callback", UserOauthController, :callback
  end
end
