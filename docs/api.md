# Fantastodo API

JSON over HTTPS, used by the Android app. Every path below is under `/api`.
Request bodies are JSON (`content-type: application/json`). IDs are UUIDs,
dates are `YYYY-MM-DD` in the user's timezone, times are `HH:MM`, and
timestamps are UTC ISO 8601.

## Errors

```json
{"error": {"code": "invalid", "message": "Validation failed", "fields": {"title": ["can't be blank"]}}}
```

| Status | When |
| --- | --- |
| 400 | Missing parameters, malformed ids |
| 401 | Missing or expired access token (refresh and retry) |
| 403 | You can see the list but not change it (`forbidden`) |
| 404 | Not found, or not yours |
| 422 | Validation failed (`fields`) or a rule was broken (`code` says which, e.g. `inbox`, `cycle`, `already_shared`) |

## Authentication

Sign in once to get a token pair:

```json
{"access_token": "...", "refresh_token": "...", "token_type": "Bearer",
 "access_expires_at": "2026-12-13T02:00:00Z", "refresh_expires_at": "2027-03-13T01:00:00Z"}
```

Send `Authorization: Bearer <access_token>` on every request. The access
token lasts an hour; the refresh token lasts 90 days and works once:
refreshing returns a new pair and retires the old one.

| Method | Path | Body | Notes |
| --- | --- | --- | --- |
| GET | `/auth/providers` | | `{password, google, oidc: {name} \| null, registration}`: which buttons to show |
| POST | `/auth/login` | `email, password, device_name?` | 201 with tokens; 401 `invalid_credentials`; 403 `password_disabled` when the server is SSO-only |
| POST | `/auth/refresh` | `refresh_token` | 200 with tokens; 401 means sign in again |
| POST | `/auth/sso/token` | `code, code_verifier, device_name?` | Finishes an SSO sign-in (below) |
| DELETE | `/auth/session` | | Signs this token pair out |

### SSO (Google, Authentik and other OIDC providers)

PKCE (RFC 7636, S256):

1. Make a random `code_verifier` (43-128 characters) and
   `code_challenge = base64url(sha256(code_verifier))` without padding.
2. Open `https://<server>/auth/<provider>?client=mobile&code_challenge=<challenge>`
   in a browser tab, where provider is `oidc` or `google`.
3. After sign-in the server redirects to
   `fantastodo://auth/callback?code=<code>`, or on failure to
   `fantastodo://auth/callback?error=sign_in_failed&message=...`.
4. Within two minutes, POST the code and the verifier to `/auth/sso/token`.
   A code works only once.

## Account

| Method | Path | Body |
| --- | --- | --- |
| GET | `/me` | |
| PATCH | `/me` | any of `display_name, timezone, status_cycle (todo_done \| todo_progress_done), auto_reminder_minutes (null = off), light_theme, dark_theme` |

A user looks like this:

```json
{"id": "...", "email": "a@b.co", "display_name": "Alice", "timezone": "America/Chicago",
 "status_cycle": "todo_done", "auto_reminder_minutes": 0,
 "light_theme": "light", "dark_theme": "dark", "ai_sort": false,
 "today": "2026-12-12"}
```

`light_theme` and `dark_theme` are the account's theme picks (ids from
`Fantastodo.Themes`: light ones are `light, solarized-light,
catppuccin-latte, vscode-light`; dark ones are `dark, solarized-dark,
tokyo-night, cobalt, vscode-dark, github-dark, gruvbox-dark`). Whether a
device shows the light or dark one is the device's own setting.

`ai_sort` is true when the user has saved a Claude or OpenAI API key for AI
sorting (on the website's Settings page; the API doesn't take keys). Show the
wand buttons only then.

## Lists and sections

| Method | Path | Body | Notes |
| --- | --- | --- | --- |
| GET | `/lists` | | `{lists: [node], shared: [node]}` |
| POST | `/lists` | `name, kind?, color?, parent_id?` | kind: `tasks`, `checklist`, `shopping`, `notes` |
| GET | `/lists/:id` | | `{list, sections, items, members}`. Done items are included. |
| PATCH | `/lists/:id` | `name?, kind?, color?` | Owner only |
| DELETE | `/lists/:id` | | Owner only; not the Inbox |
| POST | `/lists/:id/move` | `parent_id, before_id` | Owner only |
| POST | `/lists/:id/reset` | | All done items back to todo (checklists) |
| POST | `/lists/:id/leave` | | Removes your share of someone else's list |
| POST | `/lists/:list_id/sections` | `name` | |
| PATCH | `/sections/:id` | `name` | |
| DELETE | `/sections/:id` | | Its items move to no section |
| POST | `/sections/:id/move` | `before_id` | |

A tree node is a list plus `open_count` and `children`:

```json
{"id": "...", "name": "Home", "kind": "tasks", "color": null, "inbox": false,
 "collapsed": false, "parent_id": null, "owner_id": "...", "role": "owner",
 "open_count": 3, "children": []}
```

`role` is `owner`, `edit` or `view`. A share covers the list's sub-lists.

Reordering always says which sibling to land before (`before_id`, or null
for last), never an index, because clients may hide done items.

## Items

| Method | Path | Body | Notes |
| --- | --- | --- | --- |
| POST | `/quick_add` | `text, list_id?, section_id?, default_due_date?, sort?` | Parses `#list`, `/section`, `p1`-`p4`, `x3` (shopping) and a trailing date/time/repeat. Defaults to the Inbox. With `sort: true`, see AI sorting below. Returns `{item, sorting}`. |
| POST | `/lists/:list_id/items` | item fields, `section_id?` | Shopping lists reuse an item with the same name |
| GET | `/items/:id` | | `{item, reminders, events}` |
| PATCH | `/items/:id` | item fields | |
| DELETE | `/items/:id` | | |
| POST | `/items/:id/status` | `status` | `todo`, `in_progress`, `blocked`, `done`, or `next` for the user's bubble cycle. Finishing a repeating item moves it to its next date and leaves it `todo`. |
| POST | `/items/:id/move` | `list_id?, section_id, before_id` | |
| POST | `/items/:id/assign` | `assignee_id` (null to clear) | Must be a member of the list; they get a push |
| POST | `/items/:id/add_back` | `quantity?` | Puts a past shopping item back, `times_added + 1` |
| POST | `/items/:id/sort` | | 202: queues an AI sort of the item (`ai_sort` becomes `pending`). 422 `ai_not_configured` without a saved key |

Item fields you can set: `title`, `body` (Markdown), `priority` (1 = highest,
4 = none), `due_date`, `due_time`, `quantity`, `recurrence`. On PATCH,
`recurrence_text` ("every 2nd tue at 6pm") sets the repeat (and time) from
text; a phrase the server can't read is a 422 `unreadable_repeat`.

```json
{"id": "...", "list_id": "...", "section_id": null, "title": "Pay rent", "body": null,
 "status": "todo", "priority": 1, "quantity": 1, "times_added": 1,
 "due_date": "2027-01-01", "due_time": "09:00",
 "recurrence": {"type": "monthly_day", "every": 1, "day": 1},
 "recurrence_text": "every month on the 1st", "recurrence_needs_review": false,
 "assignee_id": null, "ai_sort": null, "completed_at": null, "list_name": "Home",
 "inserted_at": "...", "updated_at": "..."}
```

`ai_sort` is `"pending"` while an AI sort is queued, `"failed"` if the last
one failed (the reason is in the item's events), and null otherwise.

### AI sorting

`POST /quick_add` with `sort: true` adds the text exactly as given (no
quick-add parsing) to `list_id` (default: the Inbox) and `section_id`, marks
it `ai_sort: "pending"` and answers `{item, sorting: true}` straight away. In
the background the server asks the user's LLM to split it into items and
file each one in an existing list and section they can edit; the first
resulting item keeps the original's id. Items it can't place stay where the
capture is. List clients see the changes through the usual realtime
messages. If AI sorting isn't set up, the call is a plain quick add with
`sorting: false`, so a queued offline capture is never lost.

On failure the item stays, becomes `ai_sort: "failed"` with an `ai_sort`
event `{"state": "failed", "reason": ...}`, and the user gets a push.

`list_name` and `list_kind` are present in agenda and search results, item
details and after quick add.

**Past items** in a shopping list are its `done` items. Sort them by
`times_added` (descending), then `completed_at` (newest first).

### Recurrence

`recurrence` is null or one of:

| type | fields | example |
| --- | --- | --- |
| `daily` | `every` | every 2 days |
| `weekly` | `every, days` (ISO weekdays, 1 = Monday) | every week on Tue, Fri |
| `monthly_day` | `every, day` (-1 = last day) | every month on the 15th |
| `monthly_weekday` | `every, week` (1-4, -1 = last), `weekday` | every 2nd Tuesday |
| `yearly` | `month, day` | every March 14 |
| `after_completion` | `every, unit` (`day`, `week`, `month`) | 3 days after it's done |

Easiest is to let the server parse text: quick add understands "every 1st at
9am", "every other fri", "every 3 days after completion" and so on.

### Reminders

| Method | Path | Body |
| --- | --- | --- |
| POST | `/items/:item_id/reminders` | `offset_minutes` (before the due time) or `at` (UTC timestamp) |
| DELETE | `/reminders/:id` | |

```json
{"id": "...", "item_id": "...", "kind": "relative", "offset_minutes": 30, "at": null,
 "fire_at": "2026-12-15T14:30:00Z", "sent": false}
```

A relative reminder on an item with a date but no time counts from 9:00.

## Views

All return `{today, items}`, with items ordered by date, then time, then
priority. They include your own unassigned items plus items assigned to you.

| Method | Path | Notes |
| --- | --- | --- |
| GET | `/today` | Overdue and today |
| GET | `/upcoming?days=14` | Overdue through the next `days` (at most 90) |
| GET | `/search?q=` | Titles and notes, open items first, at most 100 |
| GET | `/assigned` | Open items assigned to you |

## Sharing

| Method | Path | Body | Notes |
| --- | --- | --- | --- |
| GET | `/lists/:list_id/sharing` | | `{shares, invites, contacts}`. Owner only. |
| POST | `/lists/:list_id/sharing` | `email, role` (`edit` \| `view`) | `{result: "shared" \| "invited"}`. Unknown addresses get an invite email. |
| PATCH | `/shares/:id` | `role` | |
| DELETE | `/shares/:id` | | |
| DELETE | `/invites/:id` | | |

## Push devices

| Method | Path | Body |
| --- | --- | --- |
| GET | `/devices` | |
| POST | `/devices` | `provider` (`fcm` \| `unified_push`), `token`, `name?` |
| DELETE | `/devices` | `token` |
| POST | `/devices/test` | Sends a test notification everywhere; `{delivered}` |

For UnifiedPush the token is the endpoint URL (HTTPS). Registering a token
again updates it, and moves it if another account had it.

Push payloads are the same JSON for every channel:

```json
{"title": "Pay rent", "body": "Due 9:00 AM · Home", "url": "/lists/<list_id>/items/<item_id>", "tag": "reminder:<id>"}
```

FCM sends it as a data-only message with the JSON string in
`data.payload`; UnifiedPush posts it as the request body.

## Realtime

Connect a Phoenix socket to `/api/socket/websocket?token=<access_token>&vsn=2.0.0`
and join:

- `lists`: receives `lists_changed` when the tree or open counts change.
- `list:<id>`: receives `list_changed` (`{list_id}`) when anything in the
  list changes.

Events are hints: refetch what is on screen. Reconnect with a fresh access
token after refreshing.
