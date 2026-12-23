# Developer Inbox

A private GitHub attention dashboard for BarShelf. It combines pull requests
that request your review with unread GitHub notifications and opens each item in
the browser.

## Requirements

1. Install GitHub CLI. BarShelf looks in `/opt/homebrew/bin`, `/usr/local/bin`,
   then your `PATH`. The widget is a workflow (BarShelf 0.7.50+) and needs no
   Deno.
2. Authenticate once with `gh auth login`.
3. Approve the widget's exact `gh` executable permission.

No token is requested or stored by the widget. It reuses the GitHub CLI's
existing authenticated session and makes no direct network request.

## Privacy and failure behavior

- Command output can contain private repository names, PR titles, and account
  details. Every `gh` command and render is marked sensitive, and the view is
  never cached.
- The allowlist contains only a fixed review-request query and a fixed
  notifications query. Arbitrary `gh` arguments cannot be run.
- Missing CLI, signed out, offline, rate-limited, empty inbox, partial API
  failure, and successful data states each have a dedicated UI instead of
  surfacing raw command errors; a failure never reads as "Inbox zero".
- Optional: **Notify about new review requests** (off by default). While it is
  on, the widget keeps the URLs of the review requests it has seen in widget
  storage (newest first, at most 100 URLs, oldest dropped) and notifies
  about new ones. A request that slips out of the 10 fetched rows and comes
  back does not notify again unless it was dropped from that history. Rows
  without a title or URL are neither counted nor notified. A failed check keeps
  the history; turning the setting off deletes it.
- `gh` returns at most 10 review requests and 30 notifications. When a list is
  full, its count and the menu bar show `+` (for example `10+`).
- Hiding notifications removes them from the list, counts, and empty state,
  and skips the notifications query (`gh api notifications`) on refresh.
- Refreshes happen on open, every five minutes while visible, after wake, and
  every twenty minutes while the popup is closed (BarShelf's background
  cadence, which also catches new review requests).

Use widget settings to show 3–10 items per section or hide notifications.
