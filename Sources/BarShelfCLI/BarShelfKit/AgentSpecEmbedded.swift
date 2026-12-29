// Generated from docs/AGENTS.md by scripts/gen-agent-spec.py (do not edit by hand).
// `barshelf agent-spec` prints the on-disk docs/AGENTS.md when found (dev checkout),
// otherwise this embedded copy - so the packaged bare binary still works.

enum AgentSpecEmbedded {
    static let markdown = #####"""
# BarShelf Widget Authoring Spec (for agents)

Everything an LLM agent needs to author a BarShelf widget end-to-end. This file
is the ground truth for the manifest, the three execution layers, the UINode
view tree, settings, appearance, permissions, triggers, and the build/test loop.
It matches the shipping code (schema v0.1). Terse by design — read once, build.

BarShelf is a macOS menu-bar app. A **widget** is a directory containing a
`widget.json` manifest plus its entry file(s). At refresh time the host produces
a **UINode** view tree (a JSON UI description) and renders it natively in the
popup. A widget never draws pixels; it emits UINode JSON.

---

## 1. Package layout

```
my-widget/
  widget.json        # manifest (required)
  <entry file>       # depends on entry.kind (see §3)
```

Entry file by kind:
- `exec`     → an executable script/binary you run (e.g. `widget.sh`); `source.command` points at it.
- `workflow` → `workflow.json` (declarative, no code).
- `script`   → `index.ts` (Deno TypeScript using the `barshelf` SDK).

The widget `id` becomes its install directory name, so keep it filesystem-safe:
letters/digits plus `-` `_` `.`, must start with a letter or digit, no `..`,
≤100 chars.

---

## 2. Decision rule — exec vs workflow vs script

Pick the **least powerful** layer that does the job:

| Use… | When | Runs |
|---|---|---|
| **workflow** | Data comes from a local command, a directory listing, an HTTPS JSON GET, or pasted/literal JSON, and the view is a straightforward mapping of that data. **Prefer this.** No code, declarative, safest. | Host-executed or literal sources → pure transforms → templated view. |
| **exec** | You need a shell/binary to compute the whole view and can emit UINode JSON (or feed a builtin data adapter). | Your command runs each refresh; stdout is the view (or adapter input). |
| **script** | You need persistent state, timers/countdowns, click handlers that mutate state, secrets, or free-form notifications — i.e. interactivity/logic a template can't express. (A workflow can notify on its own values with `alerts`, §8C.) | A long-lived Deno process talking JSON-RPC to the host via the `barshelf` SDK. |

Rule of thumb: **workflow first**; drop to **exec** only if the shell already
produces what you want; use **script** only when you need live logic/state.

---

## 3. Manifest (`widget.json`)

Unknown top-level keys are tolerated (ignored by the decoder), so `$schema` and
`version` are safe to include and recommended. Every field below is optional
except `schemaVersion`, `id`, `name`, and `entry`.

From BarShelf 0.7.5, optional `localizations` maps language codes to exact
display-text translations, for example `{"ko":{"My Widget":"내 위젯"}}`.
It translates the widget name, setting titles/options' display titles, and
workflow UI templates before expansion, plus (0.7.22+) an action's `toast` and
workflow `alerts` titles and bodies, and (0.7.32+) `permissions.exec[].purpose`. `${…}` expressions must be preserved
exactly (reordering is allowed). Commands, source definitions, action payloads,
stored setting values, ids and permissions stay unchanged. Missing or malformed
translations fall back to the original text. Exec/script widgets localize their
own output; the host never translates rendered user data.

```jsonc
{
  "$schema": "https://barshelf.jiun.dev/schema/widget-0.1.json",  // optional, tolerated
  "schemaVersion": 1,                 // REQUIRED (int)
  "id": "dev.you.my-widget",          // REQUIRED, filesystem-safe (see §1)
  "name": "My Widget",                // REQUIRED, display name
  "version": "0.1.0",                 // recommended string; used for display/updates
  "icon": "sparkles",                 // SF Symbol name
  "emptyHint": "Write your first note", // 0.7.32+: card text before the first reading (see below)

  "bucket": {                         // where it sits in the shelf
    "group": "My Widgets",            // section title
    "order": 0,                       // sort within group
    "size": "S"                       // "XS" | "S" | "M" | "L"  (XS = menu-bar)
  },

  "entry": {                          // REQUIRED
    "kind": "exec",                   // "exec" | "workflow" | "script" | "builtin"
    "runtime": "deno-ts@1",           // script only; only "deno-ts@1" is supported
    "main": "workflow.json"           // entry file; default: script→index.ts, workflow→workflow.json
  },

  "source": {                         // exec/script data source (see §4/§6)
    "kind": "exec",                   // "exec" | "script"
    "command": ["./widget.sh"],       // exec: argv
    "discover": ["$MYTOOL", "~/bin/tool", "PATH"], // optional binary discovery; a bare name never resolves to a file inside a widget folder
    "timeoutMs": 5000,
    "output": "viewtree",             // "viewtree" (emit UINode) | "data" (feed adapter)
    "adapter": "aas.usage"            // only when output="data"; builtin adapter name
  },

  "refresh": {                        // see §8
    "onOpen": true,
    "interval": 60,                   // seconds; omit/null = no interval polling
    "staleAfterSec": 30,
    "watchPaths": ["~/Downloads"],    // FSEvents paths, 250ms debounce, ~ expands
    "runInBackground": false,
    "popupOnly": false,                // true = visible onOpen + manual refresh only
    "triggers": ["wake", "popup-open", { "fs": "~/Downloads" }, "url"]  // R12, see §8
  },

  "statusItem": {                     // menu-bar promotion, see §8A
    "mode": "none",                   // "none" | "icon" | "text" | "dynamic"
    "icon": "cpu.fill"                // SF Symbol; falls back to manifest `icon`
  },

  "permissions": { /* see §9 */ },
  "settings": [ /* see §5 */ ],
  "appearance": { /* see §7 */ }
}
```

Notes:
- `refresh.interval` **null / omitted = no polling** (cache-first). Set a number of
  seconds to poll.
- `source.output: "data"` routes stdout through a builtin adapter (`source.adapter`).
  Only a small set of builtin adapters exists; for anything custom use
  `output: "viewtree"` and emit UINode JSON yourself.
- `emptyHint` (BarShelf 0.7.32+, optional) is the one line a card shows before
  the widget has drawn anything: say what to do or what will appear ("Write your
  first note", "Plug in a display"). Translate it in `localizations`. Without it
  the card says it is waiting for the first refresh. A widget that can be empty
  after it has run should still draw its own `empty` node (§10).
- **`category`, `screenshot`, and `readme` are NOT manifest fields.** They live on the
  *registry* entry (see §11). Do not put them in `widget.json`.

---

## 4. exec layer

`entry.kind = "exec"`, `source.kind = "exec"`. The host runs `source.command`
(argv; first element resolved against `source.discover` if given), captures
stdout, and:

- `output: "viewtree"` → stdout **is** a UINode JSON object (see §12A).
- `output: "data"` → stdout is fed to the builtin `source.adapter`.
- `output: "xbar"` (BarShelf 0.7.35) → stdout is the xbar / SwiftBar plugin
  text format (§4A).

Exec that runs any command requires a matching `permissions.exec` allowlist
entry (§9). `timeoutMs` bounds runtime.

## 4A. xbar / SwiftBar plugins (`output: "xbar"`) — BarShelf 0.7.35

`barshelf install ./battery.5m.sh` (a local plugin file: executable, or starting
with `#!`) wraps it in a widget folder `xbar.<name>/`: the plugin under its own
name, made executable, plus a `widget.json` with `source.output: "xbar"`,
`refresh.interval` from the file name, `statusItem.mode: "dynamic"`,
`minHostVersion: "0.7.35"`, and one exec permission: the plugin itself, any
arguments. The plugin's text is read for `<xbar.title>`/`<xbar.version>`
metadata and never run before the person allows it, like any exec widget.
From 0.7.56 a plugin's GitHub address works too, in the app's **Install from
URL…** and in `barshelf install`: the page of the script
(`https://github.com/matryer/xbar-plugins/blob/main/…/name.5m.sh`) or its raw
address. Only that one file is downloaded; it must start with `#!`. For a
plugin on another site, download the file first. Its folder is
`xbar.<name>-<hash>`, the hash of `owner/repo/path`, so two authors' plugins of
one name stay two widgets; the same file from another branch updates the first. The address of
one commit (`/blob/<sha>/…`, a gist's Raw button) is a widget of its own, and
the permission text shows the commit: GitHub serves forks' commits under the
original repository too.

**A changed plugin asks again** (0.7.56): the exec permission records the
script's SHA-256 (`contentSHA256`), so installing a different script over an
allowed one needs a new approval. Editing the installed file by hand does not. A package that
carries `contentSHA256` but is not exactly what BarShelf makes from that script
(another script, extra files, changed settings) is refused; leave the field out
of a `widget.json` you write. Nor does a package replace an
installed plugin with another script: update it from its own file or address.

**File name → interval**: the segment before the extension, `<n>ms|s|m|h|d`
(`cpu.10s.sh` = 10 s, `a.500ms.sh` = 0.5 s, subject to BarShelf's own minimum
cadence). No interval segment (`my.weather.sh`) means every minute, as in xbar,
and the whole stem names the widget (`xbar.my-weather`). Zero, negative or over
a year is refused.

**Format**: lines before the first `---` are titles; the first is the menu bar
reading (its `sfimage` the icon, its `color` the tint), the rest appear at the
top of the card. Lines after are the card. The text ends at the **first** `|`
(a literal pipe cannot be in the text, as in xbar and SwiftBar); parameters are
`key=value`, `key="a b"` or `key='a b'` (inside quotes `\"`, `\'` and `\\`
are literal; other backslashes stay), keys case-insensitive, the last of a
repeated key wins. No shell reads them: `$HOME`, `$(…)` and backticks stay as
written. A line with an unclosed quote shows its text and does nothing. Each
leading `--` nests a line one level under the one above (shown as an inset
group, at most 4 deep; a jump of two levels counts as one); `---` is a
separator, `-----` one inside a submenu. At most 400 lines are read.

| Parameter | In BarShelf |
| --- | --- |
| `href` | Opens the link — **`http`/`https` only**; `file:`, app schemes and x-callback URLs do nothing. |
| `bash` / `shell` + `param0`…`param32` | A `run` action. Params in numeric order (SwiftBar's `param0` and xbar's `param1` both work; gaps skipped, higher indices dropped). Must match `permissions.exec`: the plugin calling itself (`bash='$0'`, any absolute path that resolves to the plugin file) is rewritten to the declared `./<file>`; **any other command is blocked** until added to `permissions.exec`. The install prints the literal ones it found. |
| `terminal` | `false` or omitted: runs in the background (xbar's default; SwiftBar defaults to `true`). `true`: **not supported** — the row shows "Opens Terminal — not supported" and does nothing. |
| `refresh=true` | With `bash`: refresh after the command. Alone: a refresh button. With only `href`: ignored. |
| `color` | Nearest BarShelf tint (`danger`, `warning`, `good`, `accent`, `secondary`) from a name or `#rgb`/`#rrggbb`; SwiftBar's `light,dark` pair picks by appearance. |
| `sfimage` | The row's (or the menu bar item's) SF Symbol. |
| `emojize` | `:shortcode:` emoji from a built-in list of common ones; `emojize=false` keeps the text. Unknown codes stay as written. |
| `tooltip` | Hover text. |
| ANSI colour codes | Stripped. |
| Fixed-width text | `font=` naming a fixed-width face (Courier, Menlo, Monaco, anything with "mono") draws the line in the code face on one line, sized so the widest such line of the list fits; other faces are ignored. `trim=false` keeps the line's leading spaces. |
| **Not supported** (ignored) | `size`, `length`, `ansi`, `image`, `templateImage`, `alternate`, `dropdown`, `checked`, `key`, `md`, `sfcolor`, `sfconfig`, `sfsize`, `symbolize`, `badge`, `webview`, `webvieww`, `webviewh`, `shortcut`; SwiftBar `<swiftbar.schedule>`, refresh on wake/hide flags and other `<swiftbar.*>` options. |
| **Refused at install** | Streaming plugins (`<swiftbar.type>streamable</swiftbar.type>`). |

**Variables** (0.7.56): each `<xbar.var>type(NAME=default): description</xbar.var>`
becomes a setting of the widget and reaches the plugin as the environment
variable `NAME`, on refreshes and actions. `string`, `number`, `boolean` and
`select … [a, b]` map to `string`, `number`, `boolean` and `enum`. A `string`
whose name says it is a credential (`TOKEN`, `KEY`, `SECRET`, `PASSWORD`, `AUTH`,
`PIN`, `WEBHOOK_URL`…) becomes a `secret`: the person types it in the widget's settings, BarShelf keeps it in the
Keychain, its default is dropped, and the plugin is marked `sensitiveOutput`
(readings not kept on disk, no desktop widget). Names every command already gets (`PATH`,
`HOME`, `LC_*`, `DYLD_*`, `BARSHELF*`…) are ignored, and at most 40 are read. A
plugin with variables needs `minHostVersion: "0.7.56"`.

`bash=` takes precedence over `href=` on the same line. Plugins see
`BARSHELF=1`, `XBARDarkMode=true|false` and `OS_APPEARANCE=Light|Dark` on
refreshes and actions, the usual scoped environment otherwise; not
`SWIFTBAR=1`, because plugins use it to switch on SwiftBar-only features.
Once allowed, a plugin runs with your access, like any program you run: the
allowlist decides what BarShelf launches, not what the plugin does.

---

## 5. `settings[]` — user-configurable inputs

Each entry describes one setting; the host generates the UI and passes values to
workflows (as `${settings.<key>}`) and scripts. Fields (all optional, decode-only
shape):

```jsonc
{
  "key": "folder",         // identifier used in ${settings.folder}
  "type": "directory",     // e.g. "string" | "integer" | "number" | "boolean" | "enum" | "directory" | "secret" (plugins only, §4A)
  "title": "Folder",       // label shown in settings UI (label also accepted)
  "options": ["a", "b"],   // for enum types
  "min": 1, "max": 48,     // numeric bounds
  "default": "~/Downloads", // default value (any JSON type)
  "hint": "e.g. ~/Projects" // one line under the control (0.7.32)
}
```

`integer` gets a field with a stepper; `number` (0.7.32) a decimal field, for a
latitude or a price; before 0.7.32 hosts drew `number` as a text field. An
`enum` whose stored value is no longer among its `options` still shows that
value, so changing the options doesn't blank a user's choice.

The host also shows a built-in **Appearance** section for every widget (accent,
density, card style, show-header) on top of your `settings[]`.

---

## 6. script layer (Deno + `barshelf` SDK)

`entry.kind = "script"`, `entry.runtime = "deno-ts@1"`, `source.kind = "script"`,
`source.output = "viewtree"`, entry file `index.ts`. The script is a long-lived
Deno process (run with `--no-remote --no-prompt`, read-only access to its own
dir) that talks JSON-RPC to the host via the SDK. Import with:

```ts
import { barshelf, ui, action, type WidgetLoadContext, type WidgetActionContext, type WidgetTimerContext } from "barshelf";
```

Register handlers and start the loop:

```ts
export default barshelf.widget({
  load,     // (ctx: WidgetLoadContext)   — first run / open / manual / timer / interval
  action,   // (ctx, event)               — a UINode action of type "event" fired
  timer,    // (ctx, event)               — a scheduled timer fired
});
```

Host APIs (all `async`, reachable via `barshelf.*`, the short alias `bsf.*`, or the context object):

- `barshelf.render(root: UINode, opts?)` — push a view tree. `opts`: `{ status?, cacheRoot?, nextRefreshAt?, cacheTtlMs?, sensitive? }`. `cacheRoot` is an explicitly redacted, non-sensitive cold-start fallback; the host may persist it even when the live root is sensitive.
- `barshelf.exec.run({ command, args?, parse?, timeoutMs?, sensitive?, env? })` — run an allowlisted command; `parse`: `"text" | "json" | "lines"`. Needs `permissions.exec`.
- `barshelf.storage.get/set/delete/list(prefix?)` — per-widget KV store, ~1 MB quota. **No permission needed.**
- `barshelf.secret.get/set(key[, value])` — Keychain-backed; account `<widgetId>/<key>`. Needs `permissions.keychain`.
- `barshelf.timer.once(id, atMs) / after(id, delayMs) / every(id, intervalMs) / clear(id)` — schedule callbacks into your `timer` handler.
  Script timers are explicitly scheduled work and remain active in the background
  unless the user enables **Pause while the popup is closed**. With that option,
  hidden script timers have no active timer source; overdue callbacks resume once
  on visibility, without replaying every missed interval. Visible menu-bar and
  Dock widgets continue running. While the screen is locked or the display is
  asleep, `every` is held back for all widgets and resumes with one callback;
  `once` and `after` still fire, so set one of those for a moment that must
  notify. `refresh.runInBackground` governs the host's
  interval refreshes, not these script-created timers.
  When any widget folder changes, a running script keeps going unless its own
  `widget.json`, entry file or code files (`.ts`, `.js`, `.wasm` and the like)
  changed; one that had a timer is then started again. Edits to JSON or other
  data files do not restart it: turn the widget off and on after changing a
  JSON file it imports.
- `barshelf.notify.show({ title, body? })` — system notification. Needs `permissions.notifications`.
- `barshelf.log(level, message)` — `"debug" | "info" | "warn" | "error"`.
- `ui.*` / `action.*` — typed UINode / NodeAction builders plus higher-level UI components (`header`, `metricCard`, `meterRow`, `stat`) for production-looking widgets (see §10).

The script never touches the network or filesystem directly — everything goes
through `barshelf.*`, which the host gates by manifest permissions.

---

## 7. `appearance` — theming (R12)

Author defaults; the user can override each field in settings. All fields
optional; omitted = inherit. Lenient decode (a bad value becomes `nil`, never a
parse failure). Neutral (all absent) renders exactly as an un-themed widget.

```jsonc
"appearance": {
  "accent": "blue",       // SF color name: default|blue|purple|pink|red|orange|yellow|green|gray  OR  "#RRGGBB"
  "density": "regular",   // "compact" | "regular"   (compact tightens row spacing/fonts ~0.85x; the card inset stays 12)
  "cardStyle": "plain",   // deprecated (0.7.32): "tinted" is ignored; cards are never washed in the accent
  "showHeader": true      // false hides the card header row (refresh stays in the context menu)
}
```

Effective appearance = user override merged over author default merged over
neutral (field-wise, user wins). `accent` recolors progress/meter/badge/link;
`density` scales the widget's own padding and text. The accent colours the
card's icon tile and the widget's numbers and bars, never the whole card.

---

## 8. `refresh` and triggers

- `onOpen` — refresh when the widget's page becomes visible (including the
  selected page when the popup opens). Offscreen pages stay lazy.
- `interval` — seconds between polls while the widget is visible; omit/null =
  no polling. Closed-popup background polling still follows `runInBackground`.
- `staleAfterSec` — cached view considered stale after N seconds.
- `watchPaths` — FSEvents-watched paths (250 ms debounce, `~` expands).
- `runInBackground` — allow relaxed polling while the popup is closed.
- `popupOnly` — when true, automatic execution is allowed only through visible
  `onOpen`. Interval, deadline, watch, wake, and event triggers are disabled;
  explicit manual Refresh remains available.
- `triggers` (R12) — event-driven refreshes. Array of mixed strings/objects;
  unrecognized entries are silently dropped:
  - `"wake"` — on system wake (`NSWorkspace.didWakeNotification`).
  - `"popup-open"` (aliases `"popupOpen"`, `"open"`) — every popup open, debounced ≥5 s/widget.
  - `{ "fs": "~/path" }` — a directory/file change (FSEvents, ~2 s coalesce, `~` expands).
  - `"url"` — refreshed via the deep link `barshelf://refresh?widget=<id>` (see §10 test loop).

Triggered refreshes respect scheduler coalescing (they won't double-fire with
interval polling).

---

### `widget.requested` — BarShelf 0.7.22

Workflow templates (sources included) can read `widget.requested`: `true` only
on a refresh the user asked for (the card's Refresh, a `refresh` action), never
on open, interval, resize or a settings change. Use it to keep expensive work
(a speed test, a large download) for an explicit request:
`"${if(or(widget.requested, <due by schedule>), 'run', 'skip')}"`.

Note that `${…}` in a command is a workflow template even inside a shell script:
write shell defaults as `[ -n "$x" ] || x=0`, not `${x:-0}`.

## 8D. Password vaults (`permissions.vault`) — BarShelf 0.7.22 (Touch ID 0.7.23)

A widget can let BarShelf unlock a password manager and offer its items, without
ever seeing a secret. BarShelf drives the manager itself (built-in providers
only; today `"bitwarden"`, the `bw` CLI); the widget cannot choose its commands.

```jsonc
"permissions": { "vault": { "provider": "bitwarden", "idleLockMinutes": 10, "maxSessionMinutes": 60 } }
```

- Source `{ "use": "vault.items" }` → `{ state: "locked"|"unlocking"|"unlocked"|"error", items: [{ handle, name,
  username, host, totp, hasUsername }], count, truncated, error?, resumable, biometry? }`.
  `account` (0.7.27): `"signedIn"`, `"signedOut"` or `"unknown"` for BarShelf's
  own CLI profile; while `"signedOut"`, `vaultUnlock` opens BarShelf's sign-in
  (server, email, master password, then a two-step code if the account asks).
  `"unlocking"` (0.7.25): the master password or Touch ID is being checked; the
  card is refreshed when that starts and when it ends. `resumable` (0.7.23):
  Touch ID can reopen the vault; `biometry: "touchID"` when
  Touch ID is usable right now (not, say, with the lid closed). `handle` is an
  opaque token valid only for the current unlock; there is no item id, password,
  note or TOTP seed.
- Actions: `{ "type": "vaultUnlock" }` (BarShelf's own password prompt; the
  master password goes to the provider through stdin and is not kept),
  `{ "type": "vaultUnlock", "value": "password" }` skips Touch ID,
  `{ "type": "vaultLock" }` (always a full lock),
  `{ "type": "vaultSignOut" }` (0.7.30; the host confirms, locks, then signs
  BarShelf's own profile out; the user's terminal bw is untouched),
  `{ "type": "vaultCopy", "value": "${it.handle}", "field":
  "username"|"password"|"totp" }` (straight to the clipboard, marked concealed,
  cleared after 30 s).
- The session lives in memory only. It ends after `idleLockMinutes` (1–60,
  default 10) without a vault action by the user (refreshes do not count),
  `maxSessionMinutes` after unlock (5–480, default 60), on screen lock, sleep,
  quit, and when the widget is disabled, removed, reloaded or its permission
  revoked. A vault widget's renders are never cached to disk.
- Touch ID (0.7.23, the user's choice at the password prompt, off by default):
  the session is also sealed to a Secure Enclave key that needs current
  biometrics, in memory, for 8 hours after the password. Idle, the session cap
  and screen lock/sleep then lock softly (bw stays unlocked; Touch ID reopens,
  with the same or tighter limits); Lock, quit, widget changes, the 8 hours, an
  invalid session and a Touch ID lockout or enrollment change lock bw fully.
- BarShelf drives Bitwarden in its own CLI profile (0.7.27,
  `~/Library/Application Support/barshelf/bitwarden-cli`, owner-only), signed
  in once from the card, so unlocking or locking in BarShelf never touches the
  session the user's terminal `bw` holds. Each unlock syncs that profile once.
- Any change to `vault` asks for approval again.

## 8C. Workflow alerts (`alerts`) — BarShelf 0.7.21

A workflow can notify when one of its own values changes state, without a
script. Each entry under the top-level `alerts` object of `workflow.json`:

```json
"alerts": {
  "low": {
    "when": "${lte(sources.usage.worstRemainingPct, settings.lowPct)}",
    "title": "An agent account is down to ${string(round(sources.usage.worstRemainingPct))}% left",
    "body": "Open BarShelf to see which account.",
    "cooldownSec": 3600
  }
}
```

- `when` is a `${…}` expression over the same context as the view. Only an
  explicit `true`/`false` counts; anything else (a number, a missing value, an
  error) is "no reading" and changes nothing.
- The host notifies on a **rising edge**: false at the last reading, true now.
  Never on the first reading (launch, a new alert), never while it stays true,
  and not again within `cooldownSec` (default 3600) of the last alert. A rising
  edge inside the cooldown is used up, not postponed: the condition has to fall
  and rise again. "Last alert" means the last attempt; one macOS refused still
  counts. A changed alert definition starts over, and so does an alert id that
  was removed and added back. The state is the host's; `store` cannot touch it.
- Make an unavailable reading `null`, not `false`:
  `${if(eq(x, null), null, lte(x, 20))}`. `false` re-arms the alert, so a
  failed fetch followed by another low reading would notify again.
- `title`/`body` are templates; an alert whose text fails to expand does not fire.
- Requirements, checked by `barshelf validate`: `permissions.notifications: true`,
  `minHostVersion` ≥ 0.7.21 (older hosts ignore `alerts`), and a refresh that
  runs while the popup is closed: `refresh.interval` plus
  `refresh.runInBackground: true`, not `popupOnly`.
- Cadence: while the popup is closed, and while it shows another page, the
  widget refreshes at its interval × 4 × the app's refresh multiplier (at least
  60 s), so `interval: 300` checks every 20 minutes. Battery saver ("pause while
  closed") stops that unless the widget is in the menu bar, where it keeps its
  own interval. Nothing is checked while BarShelf is quit or the Mac sleeps.
  Plan for alerts that are timely, not instant.
- Every alert is written to the activity log: `notify.alert` (shown),
  `notify.alert.failed` (macOS refused or failed), `notify.alert.dropped` (the
  widget was disabled, removed, reloaded or revoked before macOS answered).

---

## 8E. Source failures (`optional`, `errors.<id>`) — BarShelf 0.7.32

By default a workflow source that fails fails the whole refresh, and the card
shows the host's own message ("This widget couldn't refresh"). Mark a source
`"optional": true` to handle its failure in the view instead:

```jsonc
"sources": {
  "data": { "use": "http", "optional": true,
            "with": { "url": "https://api.example.com/v1/now" } }
},
"view": { "switch": "${coalesce(errors.data.kind, 'ok')}", "cases": {
  "offline":     { "type": "empty", "symbol": "wifi.slash", "title": "You're offline" },
  "rateLimited": { "type": "empty", "title": "Too many requests", "subtitle": "Trying again soon." },
  "ok":          { "...": "the normal view, reading sources.data" }
}, "default": { "type": "empty", "title": "Couldn't load", "subtitle": "${errors.data.message}" } }
```

- A failed optional source reads as `null` in `sources.<id>`.
- While any source has failed, the workflow's top-level `empty` is not used:
  a list that came back empty because its source failed shows your error
  branch, not "nothing here".
- `errors.<id>` is `null` when the source succeeded, and otherwise
  `{ "kind", "code"?, "command"?, "message" }`. Every source has an entry, so
  `eq(errors.x, null)` is safe either way.
- `kind` is one of these:
  - `offline`: not connected, or DNS failed.
  - `timeout`
  - `rateLimited`: HTTP 429, or a CLI saying so.
  - `auth`: HTTP 401/403, or a CLI asking to sign in (`gh auth login`, AWS
    `NoCredentials`, expired SSO, …).
  - `notFound`: HTTP 404, a missing file or folder, or a command that isn't
    installed. `command` names it.
  - `unreachable`: connection refused, or another HTTP status.
  - `exit`: another non-zero exit. `code` is the exit status.
  - `invalid`: output that isn't JSON, or is too large.
- `message` is one clipped line (the first line of stderr). Use it in a
  tooltip or a caption, not as the headline: lead with your own words for the
  `kind`, plus an action that fixes it (`openApp`, `openURL`, a `copyText` of
  the sign-in command).
- Permission failures are never optional: a command, path or host the
  manifest does not allow still fails the refresh. Mark the source optional
  only where the widget has something useful to say about the failure.
- Guard alerts: a `when` that reads a failed source should give `null`
  (§8C), so being offline doesn't fire or clear an alert.
- Hosts before 0.7.32 ignore `optional`. Set `minHostVersion` to `0.7.32`
  when the view relies on `errors`.

### Skipping a source (`when`) — BarShelf 0.7.50

A source may carry `"when": "${…}"`, read against `settings`, `storage` and
`widget` (not `sources`) before the source runs. When it is falsy (the same
truthiness as `if`: `false`, `null`, `0`, `""`, an empty list or object), the
source is skipped: its `with` is not expanded, no command, request or file read
happens (not even the permission check), and both `sources.<id>` and
`errors.<id>` read `null`. A source without `when` always runs.

```jsonc
"notifications": { "use": "exec", "optional": true,
  "when": "${ne(settings.showNotifications, false)}",
  "with": { "command": ["gh", "api", "notifications"] } }
```

Write the condition so a missing setting reads the way you want
(`ne(settings.x, false)` runs until the person turns it off). Use a `${…}`
expression: a plain string such as `"false"` is non-empty, so it runs. Hosts
before 0.7.50 ignore `when` and always run the source; set `minHostVersion` to
`0.7.50` when skipping matters (a command that should not run).

## 8A. Menu-bar promotion (`statusItem`)

A promoted widget draws a live value in the menu bar, next to (or instead of
sharing) the BarShelf mark.

- `mode` — `"none"` keeps the widget out of the menu bar. `"text"` shows its
  status label, `"icon"` its symbol, `"dynamic"` both. Anything but `"none"`
  makes the widget *eligible* and lists it in the menu bar picker; **nothing is
  shown until the user turns it on**, from the popup's ⋯ menu or the BarShelf
  icon's right-click menu (**Menu Bar ▸**), the BarShelf window's **Menu Bar**
  page, or the widget's settings (Menu Bar). Declaring a mode never
  takes over someone's menu bar on an update. The user can also promote a
  widget the author left at `"none"`, from its settings pane.
- The live text is the value the widget already computes: a workflow's
  `status.label`/`status.metrics`, or a script's `host.render` status. `labelFrom` /
  `tooltipFrom` on `statusItem` are accepted by the schema and **never read** —
  they are leftovers, and setting them does nothing.
- `status.label` is evaluated in the same context as the view, so it can read
  `settings.*`. Exposing a `settings` entry the label branches on is how a
  **user** chooses what the menu bar shows — the bundled `system` (which metric,
  and whether to prefix it) and `sensors` (which sensor, °C or °F) widgets do
  exactly this. Branch with `if(eq(settings.key,'x'), …, …)` so an absent or
  unknown value falls through to a sane default. Give an `enum` setting
  `optionTitles` (same length as `options`) so the picker shows "Value only"
  rather than the stored `value`. Add `"optionsSource": "system.sensors"` to an
  `enum` and the host appends every sensor this Mac can read as `key:<KEY>`;
  pass that value straight into the `system` source's `sensors` param and the
  reading comes back as `sources.<id>.sensors.picked` (`{key,name,kind,value,unit}`).
  For a location, give the place-name `string` setting `"lookup": "place"`
  beside `lat` and `lon` settings: the settings pane then offers a city search
  that fills all three (the name in the app's language), and a default place
  name with a `localizations` entry is shown translated on the card.
  For an app to open, give the `string` setting `"lookup": "app"` (BarShelf
  0.7.47; declare `minHostVersion` 0.7.47, older hosts show a text field): the pane
  shows the app's icon and name with a chooser (open apps, installed apps,
  the Applications folder) and stores its bundle ID for an `openApp` action.
  Add `"labelKey": "<key>"` to name a string setting as the app's label: unset, it shows the chosen
  app's name in the app's language, and settings offer it as an optional "Custom name" under the chooser.
  The same `labelKey` works on a `directory` setting (the folder's name as Finder shows it, "다운로드")
  and on a website address (its host, "github.com"); give the label an empty default.
  Settings are per widget *instance*, so a user
  can duplicate a widget and have each copy show a different reading.
- `status.prefix` is the short word drawn **before** the value — `CPU` in
  `CPU 23%`. Templated like `status.label`, which is the point: a widget whose
  metric the user picks cannot name itself in the manifest, so `system` emits
  `RAM` or `Disk` depending on `settings.menuBarMetric`. A fixed default can go
  in `statusItem.label` instead. The user's own entry beats both, and an empty
  one means they want no label at all.
- `status.icon` names an SF Symbol for that refresh, overriding
  `statusItem.icon`. The manifest field cannot follow a value; this can, which
  is how a battery icon tracks its level or a network one its signal.
- `status.tint` colours the cell: `accent`, `good`, `warning`, `danger`,
  `secondary` — the same words the view layer uses, so one widget says `danger`
  in both places. **Leave it off unless the colour carries meaning.** Without a
  tint the item is a template image, which follows a light or dark menu bar and
  inverts while held open; a tint trades both away for the colour. An unknown
  name loses the colour, not the value.
- `status.problem` says what is wrong when the widget refreshed but has a
  problem to report ("PowerDisplayGuard isn’t answering"); an empty result
  means nothing is. BarShelf counts it like a failed refresh: the red dot on
  its icon, with the widget's name and this text as the reason in the icon's
  tooltip and the popup. A sentence an expression picks is translated from
  `localizations`. Don't also draw a `!` in the label: that reports the same
  problem twice.
- `status.metrics` is a reusable two-reading form: each at-most-two entry has
  `label`, `value`, optional semantic `tint`, optional boolean `active`, and
  optional `accessibilityLabel`. Fields are templated like the view. Empty
  label/value default to empty; an active metric still draws an activity dot.
  Use it for any pair such as disk read/write, not a special network renderer,
  and use `accessibilityLabel` to describe values hidden from view.
- A metric can instead carry a stable `id` plus `number` (`null` means
  unknown), `format` (`decimal`, `percent`, `bytes`, `bytesPerSecond`),
  `unit`, and `precision` (0–3). Numeric bytes use SI base 1000 and percent is
  0–100. `value` remains useful for nonnumeric text. Stable ids let a person
  reorder, hide, relabel, or tint the same reading without coupling a setting
  to its current row position.
- `statusItem.presentation`, workflow `status.presentation`, and a script
  render's `status.presentation` accept sparse defaults: `showValues`,
  `showUnits`, `precision`, `color` (`automatic`, `monochrome`, or a semantic
  tint), `width` (`auto` reserves room for `digits` integer digits so a
  reading going from 9 to 10 does not move the bar — the default; `fixed` uses
  `valueWidth`, 32–120 pt; `fit` follows the text), `digits` (1–6, default 2),
  `alignment` (`leading`/`center`/`trailing` for the rows), `numberAlignment`
  (`right`, the default, keeps the last digit and unit still; `left` starts the
  number where the label does), `weight`, `size` (`small`/`regular`/`large`), `metricOrder`,
  and `metricOverrides` keyed by metric id (`label`, `hidden`, `tint`). The
  host resolves each field as **user preference → render → manifest**, so
  authors should only set defaults. People also pick a refresh interval per
  menu bar item; that is theirs alone, not a presentation field.
- Scripts can import `menuBar` from `barshelf`: use
  `menuBar.metric('cpu', 23.4, { label: 'CPU', format: 'percent' })`,
  `menuBar.metric('ram', 12_800_000_000, { label: 'RAM', format: 'bytes' })`,
  or `menuBar.metric('power', 18.6, { label: 'Power', unit: 'W', precision: 1 })`.
  Pass at most two readings through `menuBar.status([...], { presentation: { showUnits: true } })`.
- `statusItem.profiles: true` marks each of `status.metrics` as a profile of
  its own (an account, a host). When the user picks the **Cluster** menu bar
  layout, every profile gets its own chip (named by the metric's `label`,
  ringed by its percentage, red-dotted for a `danger` tint), up to 8 chips in
  total. The text and item layouts are unaffected.
- `statusItem.style` picks the layout: `"inline"` draws the label beside the
  value, `"stacked"` puts it above in smaller type, and `"metrics"` draws up
  to two independent metrics in its own status item. Stacked and metrics both
  take their own item.
- Widgets that show a label **share one status item** with the BarShelf mark
  (`✦ 42% · 61% · 58°`); a widget can be split into its own item from the
  BarShelf window's Menu Bar page or the widget's settings, and each separate
  item carries its own right-click
  menu (show, refresh, merge back, remove). An `"icon"`-only widget always gets
  its own item, since an icon cannot join a text strip — but a user who sets an
  **emoji** as the icon can share the strip, because an emoji is text.
- The user can override the icon per widget with an SF Symbol name or an emoji,
  and turn it off entirely. An author cannot set that; it is presentation the
  person running BarShelf owns.
- At most 5 widgets are drawn. Labels are collapsed to one line and clipped to
  14 characters.
- A promoted widget keeps polling at its own `refresh.interval` **while the
  popup is closed** — it is exempt from the `runInBackground` requirement and
  from the 5 s / 60 s interval floors (its own floor is 1 s). Give it an
  interval it can actually sustain. The app-wide "pause when closed" battery
  saver pauses hidden shelf work; menu bar and Dock widgets keep refreshing.
  Remove a widget from those surfaces to stop its visible background updates.

---

## 8B. Desktop widgets (`desktop`, `desktopRole`) — BarShelf 0.6.1

BarShelf mirrors widgets onto macOS desktop widgets. It reads the view tree to
split it into items and to find each item's title, value, bar, and detail. That
works for cards, sections, list rows, and label–value rows. When it guesses
wrong, say what you mean. Older hosts ignore both fields.

```json
"desktop": { "style": "meters", "offer": true }
```

- `style` is the layout used while the user leaves Style on Automatic. The
  values are `bigValue`, `meters`, `list`, and `grid`.
- `offer: false` keeps the widget out of the desktop widget's list. Sensitive
  widgets are never offered anyway.

On any UINode, `desktopRole` marks what the node is on the desktop:

- `item` marks one choosable item. Once any node is marked `item`, only the
  marked nodes become items.
- `title`, `subtitle`, `value`, `detail`, and `status` set that field to the
  node's first text.
- `hide` leaves the node out of desktop widgets entirely. It is not even
  written to the shared folder.

The popup ignores `desktopRole`.

---

## 9. Permission model

Declared in `permissions`; approval is **per-widget and all-at-once**: the host
hashes the whole declared set and asks the user to approve on first run. (A
widget that ships inside BarShelf is approved in its install window instead.)
**Deny-by-default** — nothing gated runs until approved. Changing the declared
permissions invalidates approval (re-approval required), except when an update
only removes or narrows grants the user already approved: then the approval
still holds. Adding or widening anything — a path, host, variable, argv
pattern, output limit, an exec entry's position — asks again.

```jsonc
"permissions": {
  "exec": [                          // allowlist of runnable commands
    {
      "command": "/bin/ls",          // exact command
      "allowedArgs": [["-la", "*"]], // argv patterns (excl. command); "*" = exactly one arg
      "env": ["HOME"],               // env vars this command may receive
      "maxOutputBytes": 65536,
      "sensitiveOutput": false,      // true → output treated as sensitive (redacted/cleared)
      "purpose": "List the files in a folder" // what the command does, shown when asking for permission
    }
  ],
  "network": ["api.github.com"],     // hosts the widget may HTTPS-GET (enables workflow "http" source)
  "readPaths": ["~/Downloads"],      // paths the widget may read (e.g. fs.directory source)
  "env": ["HOME", "PATH"],           // env vars exposed to processes
  "keychain": true,                  // allow barshelf.secret.* (Keychain)
  "notifications": true,             // allow barshelf.notify.show
  "system": ["cpu", "memory", "sensors", "network"], // telemetry groups the "system" source may read
  "quitApps": true,                  // allow quitApp actions (user confirms each quit)
  "reminders": true,                 // 0.7.48: the "reminders" source (EventKit; macOS asks once)
  "calendar": true                   // 0.7.48: the "calendar" source (EventKit; macOS asks once)
}
```

`purpose` (0.7.32+) is optional display text: a short phrase saying what the
command does for the user ("Read the battery level", "List your containers"),
not how. The permission request shows it instead of the command line, with the
exact command behind "Details". Without it the request says only "Run <tool>"
(or, for `sh -c`, the commands the script calls). Translate it like any other
display text, through `localizations` with the English phrase as the key. It is
not part of the permission hash, so adding or rewording it never asks the user
again. Give every entry that does the same job the same `purpose`: identical
phrases are shown once.

Gating specifics:
- Any exec (workflow `exec` source, UINode `run` action, `barshelf.exec.run`) must
  match an `exec` allowlist entry.
- The workflow **`http` source requires a non-empty `network` list** (the R12
  `network` permission). https only; GET only; 20 s timeout; 5 MB cap; no
  redirect downgrade to non-https.
- `readPaths` is the only filesystem grant. Workflow `fs.directory` listing
  and `watch: true` retain the same authorized directory handle, so a later
  symlink substitution cannot retarget access. The stale `permissions.files`
  draft form is rejected; migrate it to `permissions.readPaths`.
- The workflow **`system` source requires `permissions.system`**: every metric
  group it reads (`cpu`, `memory`, `disk`, `sensors`, `network`, `processes`) must be declared, and an
  undeclared group fails the refresh. No subprocess and no file access are
  involved, so no `exec`/`readPaths` entry is needed. `processes` is sampled
  only when a source names it in `metrics` (never by an omitted `metrics`).
- The workflow **`reminders` source requires `reminders: true`** and
  `minHostVersion` 0.7.48. `{ "use": "reminders", "optional": true, "with": { "limit": 3 } }`
  → `{ count, items: [{ title, kind, date, time }] }`: every unfinished
  reminder counted, the soonest `limit` (default 3, at most 20) listed with
  day-only dates counting as the end of their day and undated ones last.
  `kind` is `"overdue"`, `"today"`, `"tomorrow"`, `"date"` or `"none"`;
  `date` ("Dec 7") and `time` ("3:05 PM", empty for a day-only reminder)
  are in `widget.locale`. Titles are one line, at most 80 characters. macOS
  asks for Reminders access only while the card is open or after the card's
  `refresh` button; until then an optional source fails with
  `errors.<id>.kind == "auth"` and message `"reminders-access-not-asked"`
  (offer a `refresh` button), and after a refusal with
  `"reminders-access-denied"` (link to
  `x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders`).
  The widget counts as sensitive: no logged output, no cached renders.
- The workflow **`calendar` source requires `calendar: true`** and
  `minHostVersion` 0.7.48. `{ "use": "calendar", "optional": true, "with": { "days": 7, "includeAllDay": false } }`
  → `{ status: "empty", lookAheadDays }` or `{ status: "ok", lookAheadDays,
  title, startMs, endMs, allDay, calendar, location, meetingURL, running,
  minutesUntil, hoursUntil, minutesPart, daysUntil, day, startTime, endTime,
  timeRange, spansDays }`:
  the event that starts first among those that have not ended and start
  within `days` (1–30). One under way counts (`running`, `minutesUntil` 0).
  `minutesUntil` rounds up; `hoursUntil`, `minutesPart` and `daysUntil`
  split it, since expressions have no division. `day` ("Mon, Dec 7"), the
  times ("9:05 AM") and `timeRange` ("9:05 – 9:30 AM", "오전 9:05~9:30",
  "16:11 – 17:11" on a 24-hour clock; host 0.7.49+) are in
  `widget.locale`, as macOS writes them. When `spansDays`, `timeRange` names
  both days ("Mon, Dec 7 at 11:00 PM – Tue, Dec 8 at 1:00 AM"). `meetingURL` is a Zoom,
  Meet, Teams, Webex or Whereby link from the URL field, location or notes,
  else the URL field's own http(s) link, else `""`. Access works like
  `reminders`, with messages `"calendar-access-not-asked"` /
  `"calendar-access-denied"` and the settings URL
  `x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars`.
  Note that `coalesce()` skips `""`: test these strings with `eq(x, '')`.
- The workflow **`git` source** (0.7.48) reads a Git project with the
  `/usr/bin/git` commands `permissions.exec` allows:
  `["-C", "*", "status", "--porcelain=v2", "--branch", "--untracked-files=normal"]`
  (required), plus `["-C", "*", "log", "-1", "--format=%h%x1f%s%x1f%ct"]` and
  `["-C", "*", "remote", "get-url", "origin"]` for the commit and the remote.
  `{ "use": "git", "optional": true, "with": { "directory": "${settings.projectDirectory}" } }`
  → `{ status: "unset" }` without an absolute folder (`~` is expanded), else
  `{ status: "ok", folder, path, branch, detached, oid, upstream, ahead,
  behind, changed, hasCommit, commitHash, commitSubject, commitMs, remoteURL,
  remoteHost, github }` (`branch` is `""` when detached; `remoteURL` is the
  browser address of `origin`, without credentials). A failure's
  `errors.<id>.message` is `"git-tools-missing"` (no Command Line Tools),
  `"git-folder-missing"`, `"git-not-repository"` or `"git-failed"`. Without
  the Command Line Tools the source runs git only when the card's `refresh`
  button is pressed, since each run makes macOS offer the install. Needs `minHostVersion` 0.7.48.
- `quitApps: true` gates the `quitApp` action. Launching (`openApp`) needs no
  grant; quitting can lose work, so it is declared, approved with the rest of
  the permission set, and still confirmed by the user every time.
- `keychain` gates `barshelf.secret.*`; `notifications` gates `barshelf.notify.show`.
- `barshelf.storage.*` (scripts) needs **no** permission (per-widget sandbox). A
  **workflow** that reads `storage.*` or writes a `store` block must declare
  `"storage": true`; without it `storage` reads empty and `store` is ignored.

The install-confirm summary (`barshelf install`) prints one line per gated capability,
e.g. `exec: /bin/ls`, `network: fetches from api.github.com`, `files: reads
~/Downloads`, `system: reads cpu, sensors telemetry`, `keychain: …`,
`notifications: …`. The gallery shows the same as chips.

---

## 10. UINode catalog

The view tree is one root UINode object. `type` is a string discriminator; every
other field is optional; unknown types decode fine but render as a placeholder.
**The native renderer knows exactly these 19 types** (anything else renders as
an unsupported placeholder today):

`vstack`, `hstack`, `zstack`, `scroll`, `list`, `grid`, `section`, `card`, `text`,
`image`, `progress`, `sparkline`, `button`, `badge`, `banner`, `empty`, `divider`,
`spacer`, `none`.

Shared/common fields: `id` (stable identity, needed for lists & action routing),
`padding` (points), `widthFill` (bool), `tint`/`tone`/`foreground`
(`primary`|`secondary`|`tertiary`|`accent`|`good`|`warning`|`danger`|`neutral`),
`accessibilityLabel`, `desktopRole` (desktop widgets only, see §8B), `help` (hover
text, BarShelf 0.7.32; the place for detail such as a failure's raw message),
`menuBarCard` (BarShelf 0.7.46: `"only"` draws the node only in the card its
menu bar item opens, `"hide"` everywhere but there; empty or absent, both. A
short card on the page with every reading one click away in the menu bar, as
System's "CPU and memory" card does. Search and desktop widgets see the page's
nodes. A tag on the view's root is ignored: the root is always drawn. Needs
`minHostVersion` 0.7.46; `barshelf validate` says so).

### Containers

```json
{ "type": "vstack", "spacing": 8, "children": [ { "type": "text", "text": "A" } ] }
```
```json
{ "type": "hstack", "spacing": 8, "children": [
  { "type": "text", "text": "Left" },
  { "type": "spacer" },
  { "type": "text", "text": "Right", "role": "caption" }
] }
```
```json
{ "type": "list", "spacing": 2, "searchPlaceholder": "Search rows", "items": [
  { "type": "hstack", "id": "row-1", "children": [ { "type": "text", "text": "Row 1" } ] }
] }
```
`scroll` takes one `child`; from BarShelf 0.7.32 it also takes `children`, stacked
vertically (before that, `children` on a scroll rendered nothing).

`searchPlaceholder` enables a host-local search field on a `list`. Each
whitespace-delimited query term filters against visible row text recursively;
action payloads are excluded and typing does not re-run the widget.
A searchable list, or one with more than 12 rows, shows its first 10 rows (of
the matches while searching) and a Show All button (0.7.28); it never scrolls
inside the page. In a fixed-height card, which scrolls already, it shows every
row. Set `height` on the list to have it scroll inside that height instead.
```json
{ "type": "section", "title": "Recent", "spacing": 4, "children": [
  { "type": "text", "text": "item" }
] }
```
```json
{ "type": "card", "tone": "accent", "spacing": 6, "children": [
  { "type": "text", "text": "Account", "role": "body" },
  { "type": "progress", "style": "linear", "value": 0.72, "tint": "warning" }
] }
```

### Text

```json
{ "type": "text", "text": "12:04:33", "role": "body", "monospacedDigit": true, "lineLimit": 1 }
```
`role`: `"title"` | `"body"` (default) | `"caption"` | `"code"`.

Give `lineLimit` only to short labels that may be cut, such as a name, a
file or a title in a list. Leave it off sentences: explanations, error
details, summaries and value lines. At Extra Large or in a half-width card a
limited sentence ends in "…" mid-word. Numbers keep their units when text
wraps ("3 h", "2.4 MB", "Nov 28"), and Korean breaks only between words.

In a card, a row of exactly text, `spacer`, text (an optional leading image
is allowed; a tap action only when the label has `lineLimit: 1`) moves its
value under the label when the two do not fit side by side, so the value is
never cut. At the default text size a row whose value has `lineLimit: 1`
keeps one line, so a list stays even: the label gives way and the value
stays whole (as long as the label keeps a third of the row). To have a
list's value move under instead (a due date), leave `lineLimit` off the
value; a label wrapped beside its value that would still be cut moves the
value under too. The rows of one stack (a `vstack`, `list`, `section`,
`card` or a `scroll`'s `children`, with two or more such rows that may move
their value) take one shape: when one of them would move its value under or
cut its label, all of them put the value under the label; a label wrapped
whole beside its value moves nothing (BarShelf 0.7.48). A row whose
icon-only button is `hidden` keeps the button's height, so a list where
only some rows have one stays even.
A `spacer` takes only the room the parts beside it leave.
A text with " · " parts that does not fit on one line breaks where a
separator was (within its `lineLimit`), else wraps as written. BarShelf
0.7.47.

### Image

```json
{ "type": "image", "source": { "kind": "sfSymbol", "name": "bolt.fill" }, "size": 16, "tint": "accent" }
```
`source.kind`: `"sfSymbol"` (uses `name`) | `"fileIcon"` / `"fileThumbnail"` (use `path`; thumbnail keys cache on `modifiedAt` epoch-ms) | `"url"` (uses `url`) | `"monogram"` (uses `monogram`).

On an `sfSymbol` image, `height` and `width` (points, before the text-size
step) give the symbol a fixed box: the same `height` lines up a row of
differently shaped symbols, the same `width` (BarShelf 0.7.47) lines up the
text after a column of them, as in a launcher list. Non-numeric values are
ignored; declare `minHostVersion` 0.7.47 when a widget relies on `width`.

```json
{ "type": "image", "source": { "kind": "url", "url": "https://www.google.com/s2/favicons?domain=github.com&sz=64", "monogram": "G" }, "size": 20 }
```
`"url"` fetches a remote image (https only, GET, cached on disk) — the host loads it **only when the URL's host is covered by the widget's `permissions.network` allowlist**; while loading, on failure, or when blocked it renders the `monogram` letter tile instead. `"monogram"` renders that letter tile directly with no network (up to 2 characters).

### Progress (linear / ring, with optional host countdown)

```json
{ "type": "progress", "value": 0.62, "style": "linear", "label": "62%", "tint": "good" }
```
```json
{
  "type": "progress", "style": "ring",
  "countdown": { "from": 1720000000000, "until": 1720000030000 },
  "labelFrom": "remainingSeconds",
  "tintRules": [ { "whenRemainingLtSeconds": 10, "tint": "danger" } ]
}
```
`value` is 0.0–1.0. `countdown` (epoch ms) makes the host tick the ring 1 Hz with
no re-run; `labelFrom: "remainingSeconds"` renders the seconds left, and
`labelFrom: "remaining"` (0.7.32) a short duration ("45s", "12m", "1h5m"); `tintRules`
(first match wins) override `tint`.

Stacked meter (linear only): `segments` replaces `value`; parts are drawn left
to right, the running total is clamped to 1, and VoiceOver reads each part.

```json
{ "type": "progress", "style": "linear", "label": "CPU",
  "segments": [ { "value": 0.32, "tint": "accent", "label": "User" },
                { "value": 0.12, "tint": "warning", "label": "System" } ] }
```

### Sparkline

```json
{ "type": "sparkline", "values": "${storage.cpuHistory}", "min": 0, "max": 100, "tint": "accent", "height": 34 }
```
`values` is an array of numbers, oldest first (a whole-string `${…}` keeps the
array). `min`/`max` default to the data range plus 10 % headroom; no `tint`
draws a neutral line. `height` defaults to 34 pt and follows Compact density.
VoiceOver reads first/last/low/high.

### Script SDK component helpers

Use the component helpers when authoring script widgets; they emit ordinary
UINode JSON but avoid hand-assembling common product UI:

```ts
ui.header("Battery", { icon: "battery.100percent", badge: "Charging", badgeTone: "good" })
ui.metricCard("Charge", "86%", { tone: "good", progress: 0.86, progressLabel: "86%" })
ui.meterRow("CPU", 0.42, { valueText: "42%", tint: "warning" })
ui.stat("Source", "AC Power", { icon: "powerplug.fill", tone: "accent" })
```

### Button (carries an action, see below)

```json
{ "type": "button", "title": "Copy", "icon": "doc.on.doc",
  "action": { "type": "copyText", "value": "hello", "toast": "Copied" } }
```

An icon-only button (no `title`) must carry `accessibilityLabel`: VoiceOver
reads it, and the pointer shows it as the button's tooltip.

### Badge / Banner / Empty / Divider / Spacer

```json
{ "type": "badge", "text": "3", "tone": "danger" }
```
```json
{ "type": "banner", "text": "Rate limit reached", "icon": "exclamationmark.triangle", "tone": "warning" }
```
```json
{ "type": "empty", "icon": "tray", "title": "No files", "subtitle": "Nothing to show." }
```
```json
{ "type": "divider" }
```
```json
{ "type": "spacer" }
```

### NodeAction (on `button`, or a node's `action`)

`type` is one of: `copyText`, `openURL`, `openFile`, `revealFile`, `openApp`,
`quitApp`, `refresh`, `openSettings`, `run`, `event`.

```jsonc
{ "type": "copyText", "value": "…", "toast": "Copied", "clearAfterSec": 30 } // a secret: marked so clipboard managers skip it (0.7.50+), cleared after N s
{ "type": "copyText", "value": "…", "expiresAt": 1783442430000 }             // epoch ms; from then on a press refreshes instead of copying (0.7.50+)
{ "type": "openURL",  "url": "https://example.com" }
{ "type": "openFile", "path": "~/Downloads/x.pdf" }
{ "type": "revealFile", "path": "~/Downloads/x.pdf" }                         // reveal in Finder
{ "type": "openApp", "value": "com.apple.ActivityMonitor" }                // bundle id, name or .app path
{ "type": "quitApp", "value": "com.apple.TextEdit" }                        // or a pid; needs permissions.quitApps; user confirms
{ "type": "refresh" }                                                        // re-run this widget
{ "type": "openSettings" }                                                   // open this widget's own settings, for a card that needs a value first (0.7.53+)
{ "type": "run", "command": ["/bin/ls", "-la"], "thenRefresh": true }        // must match permissions.exec
{ "type": "event", "id": "increment", "toast": "…" }                         // script widgets: routed to action handler
```

In a `list` with `searchPlaceholder`, Return presses the only matching row when
that row has exactly one action and it is `copyText`, `openURL`, `openFile`,
`revealFile` or `openApp` (0.7.50+).

Any node may also carry `drag: { "filePath": "~/x.png" }` to make the rendered
view draggable out to Finder/other apps.

---

## 11. Registry entry (publishing) — not part of `widget.json`

To list a widget in the gallery, add an entry to `registry/index.json`. That
entry — **not the manifest** — carries `category` (gallery grouping chip) and
`screenshot` (preview image) and `readme` (a rendered Markdown/details URL), alongside `id`, `name`, `requires`, `permissions`,
and the install source. See `docs/REGISTRY.md`. Keep it out of `widget.json`.
The index may also list `packs` (0.7.21+): named sets of widget ids the gallery
installs with one confirmation; each widget still asks for its own permissions.

---

## 12. Build / test loop (the `barshelf` CLI)

```bash
barshelf new my-widget --kind workflow      # scaffold a valid widget (auto-validates)
barshelf validate ./my-widget               # decode widget.json (+workflow.json) via the real Core decoders
barshelf install ./my-widget                # install from a local dir (also: GitHub URL, .zip/.mbw, barshelf://install)
barshelf list                               # list installed widgets
barshelf pack ./my-widget -o my-widget.mbw  # package (adds manifest.sha256)
barshelf agent-spec                          # print THIS document
```

- **Dev mode:** BarShelf discovers `./widgets/<name>/widget.json` relative to the
  app's working directory **before** the install directory
  (`~/Library/Application Support/barshelf/widgets/`); on duplicate ids the dev
  copy wins. Drop your widget in `./widgets/` and it loads without installing.
- **Force a refresh** while testing the `"url"` trigger:
  `open "barshelf://refresh?widget=<id>"` (omit `?widget=` to refresh all).
- Exit codes: `0` success, `1` failure; errors go to stderr. Run `barshelf validate`
  until it prints `valid:` before installing.

---

## 12A. Worked examples (one per layer)

### A) exec — clock (emits UINode JSON)

`widget.json`
```json
{
  "$schema": "https://barshelf.jiun.dev/schema/widget-0.1.json",
  "schemaVersion": 1,
  "id": "dev.you.clock",
  "name": "Clock",
  "version": "0.1.0",
  "icon": "clock",
  "bucket": { "group": "My Widgets", "size": "S" },
  "entry": { "kind": "exec" },
  "source": { "kind": "exec", "command": ["./widget.sh"], "timeoutMs": 5000, "output": "viewtree" },
  "refresh": { "onOpen": true, "interval": 60, "staleAfterSec": 30 }
}
```
`widget.sh` (chmod +x)
```bash
#!/bin/bash
set -euo pipefail
NOW="$(date '+%H:%M:%S')"
cat <<EOF
{
  "id": "root", "type": "vstack", "spacing": 8,
  "children": [
    { "id": "title", "type": "text", "text": "Clock", "role": "title" },
    { "id": "time", "type": "text", "text": "${NOW}", "role": "body", "monospacedDigit": true }
  ]
}
EOF
```

### B) workflow — HTTPS JSON + wake trigger (R12: `http` source + `network` permission)

`widget.json`
```json
{
  "$schema": "https://barshelf.jiun.dev/schema/widget-0.1.json",
  "schemaVersion": 1,
  "id": "dev.you.gh-status",
  "name": "GitHub Status",
  "version": "0.1.0",
  "icon": "checkmark.seal",
  "bucket": { "group": "My Widgets", "size": "M" },
  "entry": { "kind": "workflow", "main": "workflow.json" },
  "refresh": { "onOpen": true, "interval": 300, "triggers": ["wake"] },
  "permissions": { "network": ["www.githubstatus.com"] },
  "appearance": { "accent": "green" }
}
```
`workflow.json`
```json
{
  "schemaVersion": 1,
  "kind": "workflow",
  "sources": {
    "status": {
      "use": "http",
      "with": {
        "url": "https://www.githubstatus.com/api/v2/status.json",
        "headers": { "Accept": "application/json" }
      }
    }
  },
  "transforms": {
    "desc": { "use": "assign", "from": "$.sources.status.status.description" }
  },
  "view": {
    "type": "vstack", "spacing": 6,
    "children": [
      { "type": "text", "text": "GitHub", "role": "title" },
      { "type": "text", "text": "${transforms.desc}", "role": "body" }
    ]
  }
}
```
Workflow sources: `use` is `"exec"`, `"fs.directory"`, `"fs.json"`, `"git"`, `"http"`, `"system"`, or
`"value"`. Values flow
into `${...}` expressions in `transforms`/`view`: reference source output as
`$.sources.<id>.<path>`, transforms as `transforms.<id>`, settings as
`settings.<key>`, and an optional source's failure as `errors.<id>` (§8E).
Expressions have string, number, `true`/`false` and `null` literals but no
array or object literals (`coalesce(x, [])` is an error); for "no list", test
`eq(x, null)` instead. From 0.7.5, `widget.locale` is the app's display language
(`ko`, `en`, etc.). Use it only for fixed display vocabulary produced by
transforms; preserve user/provider data and action identifiers. Missing or
unknown language should retain the original text for older hosts.
From 0.7.47, `date.relative` follows `widget.locale` itself ("5분 전" in Korean,
"5m ago" otherwise), so do not wrap it in your own translation.
Built-in expression functions: `string`, `concat`, `now`, `count`,
`coalesce`, `date.relative`, `date.ms`, `date.clock`, `duration.short`, `file.basename`, `file.extension`, `text.truncate`, `text.replace` (0.7.48: every literal occurrence),
`array.recent(current, previous, limit)` (0.7.50: a bounded "seen" history —
both lists front to back, first occurrence kept, as strings; null or a non-list
is empty; null/empty/object items are skipped; `limit` is clamped to 0–1000 and
a missing one means 1000. Store its result and pass it back as `previous` next
refresh instead of growing a joined string),
`if`, `and`, `or`, `not`, comparisons and arithmetic, plus (BarShelf 0.3.11+)
`switch(value, case1, result1, …, fallback)` — pick one of many readings by a
setting without nesting ifs — and `get(object, key)` for a key chosen at run
time. A widget using those declares `"minHostVersion": "0.3.11"` in
`widget.json`, so a BarShelf that is too old refuses it with "update BarShelf"
instead of failing with an "unknown function" error card. (Hosts before 0.3.11
do not know the field, so it protects from 0.3.11 on.)
Built-in transforms (`use`): `assign`, `template`, `limit`, `filter`, `sort`.
`template` returns its expanded `with`: build an object from expressions, or
reshape a list with `forEach` (`assign` only passes one value through).

**`fs.json`** (BarShelf 0.7.17+) reads one JSON file under `readPaths` in
process, with no subprocess: `{ "use": "fs.json", "with": { "path": "~/…/status.json" } }`
gives `{ exists, valid, value, modifiedAt, size, path }`. A missing file (or
missing folder inside `readPaths`) is `exists: false` and garbled JSON is
`valid: false`, so the widget can say so instead of failing. Symlinks are not
followed; a non-regular file, a path outside `readPaths`, or a file over
`maxBytes` (default 1 MB, cap 5 MB) fails the refresh. Use it instead of an
`exec` that only `cat`s a state file. `date.ms(iso)` → epoch ms (null if not a
date), `date.clock(ms)` → local `HH:mm`, `duration.short(seconds)` → `1:05` /
`12m` / `40s`. Declare `"minHostVersion": "0.7.17"` when using any of these. Repeat with
`{ "forEach": "$.transforms.x", "as": "item", "template": { … "${item.field}" … } }`.
Provide an `"empty"` node for the zero-items case.

The **`system` source** reads native telemetry (Mach / sysctl / IOKit — no
subprocess, so it is cheap enough for a menu-bar cadence). Declare every group
in `permissions.system`:

```json
{ "use": "system", "with": { "metrics": ["cpu", "memory", "disk", "sensors", "network"], "detail": false, "mount": "/", "interface": "all" } }
```

Output (percentages 0–100, bytes as bytes, temperatures °C, **`null` for
anything the machine does not publish**):

- `cpu` — `usage`, `user`, `system`, `nice`, `idle`, `coreCount`,
  `loadAverage.{1m,5m,15m}`, and `cores[]` with `detail: true`.
- `memory` — `total`, `used`, `free`, `app`, `wired`, `compressed`, `cached`,
  `usage`, `pressure` (`"normal"|"warning"|"critical"|"unknown"`),
  `swap.{total,used,free,usage}`.
- `disk` — `mount`, `total`, `used`, `free`, `usage` (the `mount` volume).
- `sensors` — `available`, `cpu`, `gpu`, `battery`, `peak`, `power` (watts),
  `fanCount`, `fans[].{index,name,rpm,min,max,usage}`, and `list[]` with
  `detail: true`. A fanless Mac reports `fans: []`; a sandboxed build reports
  `available: false` and every reading `null`, so branch on `available`.
- `network` — `available`, `interface`, `download`, `upload`, `received`,
  `sent`, `address`. Rates are bytes/s and `null` on the first sample; totals
  are bytes. `interface` selects one interface, while omitted or `all`
  aggregates physical interfaces.
- `processes` (only when named in `metrics`; `"processes": { "count": 5 }`,
  1–10) — `[{pid, name, cpu, memory, bundleID, isApp}]`, busiest first. `cpu`
  is the share of **total** CPU since the previous sample (0–100, the scale of
  `cpu.usage`; Activity Monitor's column is this × `cpu.coreCount`). `memory`
  is the physical footprint in bytes. `bundleID`/`isApp` are set for regular
  (Dock) apps. Processes this user may not inspect are left out.

`detail: true` costs roughly 4× a plain sample — leave it off for a widget that
polls in the menu bar.

### C) script — click counter (state + action handler)

`widget.json`
```json
{
  "$schema": "https://barshelf.jiun.dev/schema/widget-0.1.json",
  "schemaVersion": 1,
  "id": "dev.you.counter",
  "name": "Counter",
  "version": "0.1.0",
  "icon": "plus.circle",
  "bucket": { "group": "My Widgets", "size": "S" },
  "entry": { "kind": "script", "runtime": "deno-ts@1" },
  "source": { "kind": "script", "output": "viewtree" },
  "refresh": { "onOpen": true, "staleAfterSec": 60 }
}
```
`index.ts`
```ts
import { barshelf, ui, action, type WidgetLoadContext, type WidgetActionContext } from "barshelf";

async function render(): Promise<void> {
  const count = (await barshelf.storage.get<number>("count")) ?? 0;
  await barshelf.render(
    ui.vstack([
      ui.header("Counter", { icon: "plus.circle", badge: "SDK" }),
      ui.metricCard("Clicks", String(count), { tone: "accent" }),
      ui.button("Increment", action.event("inc"), { id: "btn" }),
    ], { id: "root", spacing: 8 }),
    { cacheTtlMs: 60_000 },
  );
}

async function load(_ctx: WidgetLoadContext): Promise<void> { await render(); }

async function action_(ctx: WidgetActionContext, event: { id?: string }): Promise<void> {
  if (event.id === "inc") {
    const count = (await barshelf.storage.get<number>("count")) ?? 0;
    await barshelf.storage.set("count", count + 1);
    await render();
  }
}

export default barshelf.widget({ load, action: action_ });
```

---

## 13. Checklist before you ship

- `schemaVersion`, `id` (filesystem-safe), `name`, `entry.kind` present.
- Every command/host you touch is declared in `permissions` (exec allowlist,
  `network` for `http`, `keychain`/`notifications` as needed).
- View tree uses only the 19 rendered node types; lists give each row a stable `id`.
- `barshelf validate ./my-widget` prints `valid:`.
- Loads in dev mode from `./widgets/` (or `barshelf install ./my-widget`), and the
  first-run permission prompt lists what you expect.
"""#####
}
