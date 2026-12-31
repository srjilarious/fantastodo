# Self-hosting Fantastodo

Fantastodo is one Phoenix release plus Postgres. Everything else (email,
push, SSO) is optional and turned on by environment variables.

## Quick start with Docker Compose

```sh
git clone <repo> fantastodo && cd fantastodo
cp .env.example .env
# Set POSTGRES_PASSWORD, SECRET_KEY_BASE (openssl rand -base64 48) and PHX_HOST.
docker compose -f docker-compose.prod.yml up -d --build
```

The app listens on port 4000. Put it behind your reverse proxy with HTTPS:
browsers only allow push notifications and service workers on HTTPS, and
OIDC providers expect an HTTPS redirect URL. The proxy has to pass
WebSocket upgrades through (LiveView uses `/live`). For Caddy:

```
todo.example.com {
  reverse_proxy fantastodo-app:4000
}
```

Migrations run automatically when the container starts.

## Deploying to your own Docker host with `just deploy`

`just deploy` builds the image on your machine and ships it over SSH, so
the server needs no source checkout, build tools or registry:

1. On the server, put a compose file and `.env` in `/opt/fantastodo`, with
   the app service using `image: fantastodo:latest` and
   `pull_policy: never` instead of `build: .` (otherwise like
   `docker-compose.prod.yml`).
2. Locally, `export FANTASTODO_DEPLOY_HOST=root@your-server` and run
   `just deploy`. It needs a clean git tree, tags the image with the commit
   sha, pipes it into `docker load` on the server, retags it `latest`, runs
   `docker compose up -d` and waits for the app to answer.

`just deploy-images`, `just deploy-rollback <sha>` and `just deploy-logs`
cover the rest. Rolling back doesn't undo migrations.

## Sign-in with Authentik (or any OpenID Connect provider)

Fantastodo speaks plain OpenID Connect, so Authentik, Keycloak, Pocket ID,
Authelia, Zitadel and others all work the same way.

In Authentik:

1. **Applications > Providers > Create > OAuth2/OpenID Provider.**
   - Client type: Confidential.
   - Redirect URI (strict): `https://todo.example.com/auth/oidc/callback`
   - Scopes: the default `openid`, `email` and `profile` mappings.
   - Leave signing on the default key.
2. **Applications > Create**, give it a slug (say `fantastodo`) and pick the
   provider. Bind users or groups under the application's **Policy/Group/User
   Bindings** to control who can sign in.
3. Copy the client id and secret into `.env`:

```sh
OIDC_ISSUER=https://auth.example.com/application/o/fantastodo/
OIDC_CLIENT_ID=...
OIDC_CLIENT_SECRET=...
OIDC_PROVIDER_NAME=Authentik      # the button says "Sign in with Authentik"
```

The login page then shows a "Sign in with Authentik" button. On first
sign-in an account is created for the email Authentik reports; an existing
account with the same email is signed into instead, so password users can
switch over without losing data.

Two more switches for SSO-only setups:

- `OIDC_ONLY=true` hides the password and magic-link forms.
- `ALLOW_REGISTRATION=false` closes password, magic-link and Google sign-up.
  OIDC still creates accounts, because Authentik decides who gets in.

Settings that need a fresh login (changing email or password) send SSO users
back through Authentik.

## Browser push (reminders)

Generate a VAPID key pair once and keep it: changing it invalidates every
browser subscription.

```sh
docker compose -f docker-compose.prod.yml run --rm app \
  /app/bin/fantastodo eval "Fantastodo.Release.gen_vapid()"
```

Put the two lines it prints in `.env`, plus
`VAPID_SUBJECT=mailto:you@example.com`. Each user then turns notifications
on per browser in **Settings**.

## Email

Email is needed for magic-link login and for inviting people who don't
have an account yet. Reminders never use email.

- Postmark: `POSTMARK_API_KEY=...`
- Any SMTP server: `SMTP_HOST`, `SMTP_PORT` (587), `SMTP_USERNAME`,
  `SMTP_PASSWORD`, `SMTP_SSL=true` for port 465.

Set `MAIL_FROM_ADDRESS` to an address your server may send from.

## AI sorting

Each user can save their own Claude or OpenAI API key under Settings to turn
on AI sorting (the wand buttons). Nothing needs setting up on the server, but
it must be able to reach `api.anthropic.com` or `api.openai.com` over HTTPS.
Keys are stored encrypted with a key derived from `SECRET_KEY_BASE`: if you
change `SECRET_KEY_BASE`, saved API keys can't be read any more and users
have to enter them again. Only the text of the item being sorted and the
names of the user's lists and sections are sent.

## Android app

See [android.md](android.md). The app asks for the server URL at sign-in,
so one build works with any instance. Android push needs a Firebase project
(`FCM_SERVICE_ACCOUNT_JSON`) or a UnifiedPush distributor on the phone.

## Backups

All data is in Postgres. A nightly `pg_dump` of the `fantastodo` database is
enough:

```sh
docker compose -f docker-compose.prod.yml exec -T db \
  pg_dump -U fantastodo fantastodo | gzip > fantastodo-$(date +%F).sql.gz
```

## Environment reference

| Variable | Needed | What it does |
| --- | --- | --- |
| `DATABASE_URL` | yes | Postgres URL (the compose file sets it) |
| `SECRET_KEY_BASE` | yes | Signs sessions and tokens, and encrypts users' AI API keys |
| `PHX_HOST` | yes | Public hostname, used in links and origin checks |
| `PORT` | no | HTTP port, default 4000 |
| `OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET` | no | OpenID Connect sign-in |
| `OIDC_PROVIDER_NAME` | no | Button label, default "SSO" |
| `OIDC_ONLY` | no | Hide password and magic-link sign-in |
| `ALLOW_REGISTRATION` | no | `false` closes non-OIDC sign-up |
| `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` | no | Browser push |
| `POSTMARK_API_KEY` or `SMTP_*` | no | Outgoing email |
| `MAIL_FROM_ADDRESS`, `MAIL_REPLY_TO` | no | Email sender |
| `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | no | Google sign-in |
| `FCM_SERVICE_ACCOUNT_JSON` or `FCM_SERVICE_ACCOUNT_FILE` | no | Android push through Firebase |
| `UNIFIED_PUSH_AUTH_TOKENS` | no | `host=token,...` for UnifiedPush servers that need a bearer token |
| `UNIFIED_PUSH_ALLOW_HTTP` | no | `true` accepts plain-http UnifiedPush endpoints (e.g. ntfy on your LAN) |
| `POOL_SIZE` | no | Database connections, default 10 |
