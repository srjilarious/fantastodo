# Fantastodo

Todos, recurring reminders and notes, built to replace Todoist. Elixir +
Phoenix LiveView, with an Android app planned (iPhone later).

Plan and decisions: `tech-notes/plans/fantastodo/plan.md`.

## Running locally

```sh
just setup     # Postgres 18 on :5434, deps, database, seeds, assets
just dev       # http://localhost:4000
```

Seed user: `alice@example.com` / `password1234`. Magic-link emails show up at
http://localhost:4000/dev/mailbox. Reset the data with `mix ecto.reset`.

Google sign-in is optional locally: copy `config/dev.secret-example.exs` to
`config/dev.secret.exs` and fill in an OAuth client.

## Model

```
User
 └─ List (tree; kind: tasks | shopping | checklist | notes; one Inbox per user)
     └─ Section (optional)
         └─ Item (status, priority, due date/time, markdown body)
              └─ ItemEvent (history)
```

All of it goes through `Fantastodo.Todos`, which takes the current scope
first and holds the access rules, so the web UI and the future JSON API
agree.

- **Status**: todo, in progress, blocked, done. A click on the bubble goes
  todo -> done (or todo -> in progress -> done, in Settings). Right-click or
  long press picks any status.
- **Shopping lists** give items a quantity ("Milk x3" in quick add, or
  right-click the bubble). Checked-off items go to **Past items**, ordered by
  how often they've been bought, ready to add back with one tap.
- **Checklists** hide done items and can be reset. **Notes** lists show items
  as documents.
- **Keyboard**: `j`/`k` move, `x` toggles, `Enter` opens, `q` quick-adds,
  `?` shows help. "p1".."p4" in quick add sets the priority.
- **Todoist import** (`/import`): projects, sections and active tasks through
  Todoist's v1 sync API. The token isn't stored; running it again skips what's
  already imported.

## Deploying

Fly app `fantastodo` (`fly.toml`), migrations run as the release command.
Secrets: `DATABASE_URL` (from attaching Postgres), `SECRET_KEY_BASE`, and
optionally `POSTMARK_API_KEY`, `MAIL_FROM_ADDRESS`, `GOOGLE_CLIENT_ID`,
`GOOGLE_CLIENT_SECRET`.

```sh
just deploy
```
