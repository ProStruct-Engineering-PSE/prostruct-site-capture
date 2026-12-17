# Analytics (PostHog)

The server sends the app's events to PostHog, the same PostHog (US region) the Hub uses. It is off until
`POSTHOG_API_KEY` is set on the server.

## How it works

- The app already records each action as a fixed, named event (`contracts/log-events.json`) and sends them to the
  server (`POST /logs`), also after working offline. The server writes them to its log, together with its own events.
- When the key is set, the server also sends a copy of each event to PostHog, in batches of up to 100, every 10 seconds.
  Code: `server/src/analytics.ts`.
- If PostHog can't be reached, the events are dropped and counted, and the server prints one warning. The server
  never slows down or stops because of PostHog.
- App events keep the time they happened on the phone, not the time they reached the server.

## Privacy

PostHog gets exactly what the server log keeps, after the same scrubbing: no emails, names, addresses, GPS,
phone numbers, file names, web addresses, tokens, photos or voice notes. A person in PostHog is the engineer's ID,
`ENG-<Hub contact id>`. To see who that is, look up the contact ID in HubSpot. There is no session replay.

## Events

Every event has `app = site_capture` (to tell them apart from the Hub's) and `environment` (`development` on the
test server, `production` later). These are not sent: `server.request`, `hub.file_url_issued`, `upload.url_issued`,
`upload.queue_status`, `auth.refresh`. Everything else in `contracts/log-events.json` is sent.

The steps of one site visit, in order (good as a PostHog funnel):

| Step | Event |
|---|---|
| Signed in | `auth.signed_in` |
| Project downloaded | `project.download_done` |
| Visit started | `visit.started` |
| Room scanned | `capture.scan_saved` |
| Visit finished | `visit.sealed` |
| Package uploaded | `upload.finalized` |

Also useful: `capture.outline_gap_found` (scan had gaps), `capture.photo_blank_rejected`, `upload.file_failed`,
`project.download_failed`, `store.space_low`, `app.crash_report`, `monitor.visit_stuck`.

## Switch it on

1. In PostHog: Project settings → **Project API key** (starts with `phc_`). Copy it.
2. On the server (Render: the service → Environment), set `POSTHOG_API_KEY` to it. Keep `POSTHOG_HOST` as
   `https://us.i.posthog.com`.
3. Save. Render restarts the server. Events show up in PostHog → Activity within a minute of using the app.

Never put the key in the repository.
