# Fantastodo

Todos, recurring reminders, shopping lists and notes, built to replace
Todoist. Elixir + Phoenix LiveView, a JSON API, and an Android app in
`android/` (iPhone later). Open source and self-hostable.

Plan and decisions: `tech-notes/plans/fantastodo/plan.md`.

- Self-hosting (Docker, OIDC/Authentik, push): [docs/self-hosting.md](docs/self-hosting.md)
- Android app: [docs/android.md](docs/android.md)
- JSON API: [docs/api.md](docs/api.md)

## Running locally

```sh
just setup     # Postgres 18 on :5434, deps, database, seeds, assets
just dev       # http://localhost:4000
```

Seed users: `alice@example.com` and `bob@example.com`, both `password1234`
(Bob shares Alice's Groceries list). Magic-link emails show up at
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
first and holds the access rules, so the web UI and the JSON API agree.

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
- **Dates**: due dates and times, repeats ("every 2nd tue at 6pm", typed in
  quick add or the item drawer), Today and Upcoming views, search.
- **Reminders**: browser push (Settings) and Android push. Never email.
- **Sharing**: share a list (and its sub-lists) by email as editor or viewer,
  assign items, see changes live.
- **Sign-in**: password, magic link, Google, or any OpenID Connect provider
  such as Authentik.
- **Todoist import** (`/import`): projects, sections and active tasks through
  Todoist's v1 sync API, with repeats and reminders converted. The token
  isn't stored; running it again skips what's already imported.

## Self-hosting

See [docs/self-hosting.md](docs/self-hosting.md): Docker Compose, reverse
proxy, Authentik/OIDC, push keys, email and backups. The API used by the
app is in [docs/api.md](docs/api.md).
