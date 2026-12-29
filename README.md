<div align="center">

<img src="assets/media/icon-512.png" width="128" alt="BarShelf" />

# BarShelf

**Everything you check, behind one menu bar icon**

Weather, calendar, battery, system stats, passwords, usage meters: native
widgets in one macOS menu bar popup. Tools with no menu bar app of their own — a
script, a command-line tool, a web page's data — show up there too.

[![Platform](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)](https://swift.org)
[![Release](https://img.shields.io/github/v/release/Open330/barshelf)](https://github.com/Open330/barshelf/releases/latest)
[![Dependencies](https://img.shields.io/badge/dependencies-zero-4c1)](Package.swift)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[**Download**](https://github.com/Open330/barshelf/releases/latest) ·
[**Getting Started**](https://barshelf.jiun.dev/guides/start-here/) ·
[**Featured Widgets**](docs/widgets/README.md) ·
[**Build a Widget**](https://barshelf.jiun.dev/guides/build-a-widget/) ·
[**Publish**](docs/PUBLISHING.md)

<a href="https://barshelf.jiun.dev/#film"><img src="assets/media/film-poster.jpg" width="640" alt="BarShelf film: the menu bar cluster with the System card open. Click to watch on barshelf.jiun.dev" /></a>

<sub>▶ <a href="https://barshelf.jiun.dev/#film">Watch the 33-second film</a></sub>

</div>

---

## Why BarShelf

Your most-checked things are scattered: a dozen menu bar icons, browser tabs,
apps you keep open just to look. BarShelf shows them as native widgets behind
**one icon, in one popup**. Start with the ready-made ones in the gallery; there
is nothing to write.

BarShelf doesn't hide or move other apps' menu bar icons. When one of its
widgets does the job of an app you kept for its icon, you can quit that app.

- **🪟 One icon, many widgets**: pages, trackpad swipe, a pinned row, and ⌘F search.
- **🧺 Ready-made widgets**: 40+ in the gallery, from the weather, your
  calendar and battery to world clocks, air quality and your next meeting.
  Packs add a few at once.
- **📊 Live in the menu bar**: turn it on for a widget and its value updates
  right on the bar (`✦ 42% · 61% · 58°`), sharing the BarShelf icon or on its
  own. Or show them as a cluster of small chips beside the icon.
- **🖥️ On the desktop too**: most widgets can also appear as macOS desktop
  widgets, mirrored from the same view. Ones that read your calendars,
  reminders, vault or other private output stay inside BarShelf.
- **🧭 A dock, if you want one**: put apps, folders, links, Shortcuts, and live
  widgets on a screen-edge dock, alongside the Apple Dock or instead of it, and
  switch profiles (⌃⌥1–9, swipe, Focus). The Apple Dock's apps can follow.
- **⌨️ Keyboard all the way**: arrows choose a widget, ⌥⌘-arrows move it,
  Return opens its settings, Delete removes it, Esc clears; ← → step through
  the menu bar's cards.
- **🎨 Looks like your Mac**: built with Apple's own frameworks. Dark mode,
  your accent color, SF Symbols. Not a web page in a window.
- **🔒 Asks before it runs**: a widget declares what it runs, reads and
  reaches, and one that needs access waits until you allow it. A red dot on the menu bar icon
  says when a widget is waiting for you; an update that only drops permissions
  keeps its approval, anything new asks again. Settings ▸ Privacy lists what
  installed widgets may use, and every decision is recorded.
- **🙈 No account, no analytics**: on its own, BarShelf connects only to GitHub
  (updates, the widget gallery), to install links you open, and, when you press
  Search for a city in Weather or Air Quality, to Open-Meteo with the name you
  typed; never your location ([privacy](docs/PRIVACY.md)). A command you allow a widget to run has your
  access, network included, so allow only widgets you trust.
- **🛠️ A home for tools that never had one**: no widget for it? Make one in
  the visual builder without code, or, if you write code, turn any command
  that prints JSON into a widget ([for developers](#for-developers)).

## Install

```bash
brew install --cask open330/tap/barshelf
```

Or grab `BarShelf-<version>-arm64.zip` from
**[Releases](https://github.com/Open330/barshelf/releases/latest)**, move it to
`/Applications`. The current v0.7.57 asset is Developer ID
signed, Apple-notarized, and includes a stapled ticket for offline verification.

Then open **BarShelf** from Applications, with either way of installing. A
welcome window helps you set up; after that, click the BarShelf icon in the
menu bar to see your widgets. No icon? Open BarShelf from
Applications again to get its window.

BarShelf checks for updates itself and can install them in place — only when
the download is signed by the same Developer ID as the running build. Homebrew
installs are left to `brew upgrade --cask barshelf`.

Full guide, `barshelf` CLI, and what to do when you can't find the icon:
**[docs/INSTALL.en.md](docs/INSTALL.en.md)** ([한국어](docs/INSTALL.md)).

> Requires macOS 14+ on Apple Silicon. Script widgets that
> don't come with BarShelf also need [Deno](https://deno.land) (`brew install deno`).

## Gallery widgets

The gallery (⋯ ▸ **Add Widget…**) has 40+ ready-made widgets, styled like
native macOS widgets, with per-widget color and a Fit or fixed-height layout.
**System** (its CPU reading already in the menu bar), **Today** and
**Quick Shelf** are added on first run; none asks for a permission or the
network, so they show readings right away. Packs add a few related widgets at once. Browse them all in
[Featured Widgets](docs/widgets/README.md) or on
[barshelf.jiun.dev/widgets](https://barshelf.jiun.dev/widgets/).

| Widget | What it shows | Data from |
|---|---|---|
| **Today** · **Calendar** · **Clock** | Big date, a month grid with today circled, a live clock. The layout adapts to the widget's size. | `/bin/date` |
| **Weather** · **Exchange** · **Stock** | Temperature, USD→KRW, and a stock quote. | web |
| **Battery** · **Network** | Battery %, and the local IP. | shell |
| **Mac Alerts** | A notification when disk space runs low, the CPU stays overloaded or your Mac gets hot. You set the limits. | native, notifications |
| **System** · **Sensors** | CPU, memory and disk meters; temperatures, fans and power draw. Both can show a live value in the menu bar. | native, no subprocess |
| **Recent Files** · **Downloads** | A grid or list of recent files with thumbnails, drag-out and click to open; what is new in Downloads since you last looked. | folder |
| **Quick Shelf** · **Next Meeting** · **Focus Timer** | A permission-free launcher, your next Calendar event with a Join button, and a countdown that survives a restart. | mixed |
| **Keep Awake** | Keeps the Mac awake for 1, 2 or 4 hours or until a set time, never indefinitely. Works with [PowerDisplayGuard](https://github.com/jiunbae/settings), which owns the power policy. | `osascript` |
| **Clipboard Shelf** | A clipboard history kept in memory only. | script |

For developers and command-line users:

| Widget | What it shows | Data from |
|---|---|---|
| **aas Usage** · **OTP Codes** | LLM usage meters from [`aas`](https://github.com/Open330/aas); TOTP codes with a countdown ring from [`otpeek`](https://github.com/jiunbae/otpeek). | CLI |
| **tend Watch** | Local and SSH-host [`tend`](https://github.com/Open330/tend) agents, grouped by host in compact `NAME / ST / ACT / LAST PROMPT` tables. | CLI + script |
| **GitHub Status** · **Project Status** · **Developer Inbox** | An HTTPS status feed, Git repository state, and GitHub review activity. | mixed |

For **tend Watch**, add one card per host: leave *SSH host* empty for this
Mac, or enter an alias from your `~/.ssh/config` (key-based, non-interactive).
The *Fleet* source shows every host `tend fleet` knows from a single card.
Remote hosts need the `tend` CLI.

Most widgets are **clickable**: like a real macOS widget, clicking the card
opens its companion app or page (Today → Calendar, System → Activity Monitor,
Stock → Yahoo Finance, Weather → Weather app, …).

## BarShelf Dock

Optional and off by default: **BarShelf ▸ Dock** adds a dock on the bottom,
left, or right edge with apps, folders, files, links, Shortcuts, and any
BarShelf widget. Run it alongside the Apple Dock or instead of it, keep several
profiles, and let each one rearrange the Apple Dock too.
See [the Dock guide](docs/DOCK.md).

## Keyboard and window extensions

Bring your Hammerspoon navigation settings into **BarShelf ▸ Automation**.
Import the supported `init.lua` profile to preserve Fn arrow mappings, monitor
shortcuts, and window cycling, then customize the generated JavaScript.
Requires Accessibility access; no additional runtime is needed.
See [setup, import scope, and scripting API](docs/AUTOMATION.md).

## Make your own widget

Nothing in the gallery fits? Open **BarShelf ▸ Create** (⌘N), or ⋯ → **Add Widget…** →
**Create Widget** in the gallery. Pick where the data comes from (a web
address that gives JSON, a folder, text you type, or a command), how it looks (list · grid ·
table · one big number · meter · plain text) with a **live preview**, then
name it. No code.

## For developers

Everything below is for people who write their own widgets. You don't need
any of it to use BarShelf.

### Three execution layers, one widget model

Every widget shares the same scheduler, permission frame, and native renderer —
it only differs in where its data comes from:

```
┌────────────────────────────────────────────────────────────────┐
│  exec       manifest declares a CLI → UINode view tree          │
│             (viewtree direct, or data + a builtin adapter)      │
│                                                                  │
│  workflow   declarative JSON DSL — sources → transforms → view  │
│             (${…} interpolation, forEach, fs.directory + QL      │
│              thumbnails, drag-out) — no code                    │
│                                                                  │
│  script     resident subprocess over JSON-RPC + TS SDK (Deno)   │
│             host-mediated exec / storage / secret / timer       │
└────────────────────────────────────────────────────────────────┘
```

### Quickstart for Agents

<div><img src="https://quickstart-for-agents.vercel.app/api/header.svg?theme=claude-code&logo=BarShelf&title=Install+BarShelf+and+build+my+first+widget&lang=Agents&mascot=hat" width="100%" /></div>

```prompt
Install BarShelf on my Mac and scaffold my first widget.

1. Download the latest release from
   https://github.com/Open330/barshelf/releases/latest, unzip the
   BarShelf-<version>-arm64.zip, move BarShelf.app into /Applications, and open it.
   The current v0.7.57 build is Developer ID signed, notarized, and stapled.
2. Download the barshelf CLI — it ships as a separate release asset
   (barshelf-cli-<version>-arm64.tar.gz). Extract it and put barshelf on my PATH.
3. Scaffold a widget:  barshelf new my-widget --kind workflow
   then validate it:   barshelf validate ./my-widget
   then install it:    barshelf install ./my-widget
4. Confirm the widget appears in the menu bar popup.

Requires macOS 14+ on Apple Silicon. Script widgets you write also need Deno (brew install deno).
```
<div><img src="https://quickstart-for-agents.vercel.app/api/footer.svg?theme=claude-code&tokens=1.2k&model=Opus+4.8&project=barshelf" width="100%" /></div>

Copy the prompt above and paste it into your AI agent to install BarShelf and
scaffold a widget. Prefer the manual steps? See [Install](#install).

### Build with an AI agent skill

Install the reusable [`barshelf-widget` skill](skills/barshelf-widget/SKILL.md)
to give your agent the authoring workflow, API references, and validation steps.
From a checkout of this repository, copy it into your Codex skills directory:

```bash
mkdir -p "${CODEX_HOME:-$HOME/.codex}/skills"
# For a first install; if it already exists, review your local copy before updating.
test -e "${CODEX_HOME:-$HOME/.codex}/skills/barshelf-widget" || \
  cp -R skills/barshelf-widget "${CODEX_HOME:-$HOME/.codex}/skills/barshelf-widget"
```

Then invoke it in Codex:

```prompt
Use $barshelf-widget to build a widget showing my review-requested GitHub PRs.
Open each PR when clicked, let me set the row limit, and install it locally.
```

The skill can also be selected automatically for BarShelf widget authoring.
It uses `barshelf agent-spec` as the host contract; script widgets additionally
use the typed SDK. The skill itself does not install the app or CLI.

**Without installing a skill**, use the standalone prompt below.

Describe the result you want — the agent can discover the BarShelf API, choose
the right execution layer, implement the widget, and validate it. Replace only
the text inside **What I want**, then paste the whole prompt into Codex, Claude
Code, or another coding agent:

```prompt
Build a production-ready BarShelf widget for me.

What I want:
[Describe the information the widget should show, where that data comes from,
what should happen when I click it, and any settings I want. Plain language is
fine. Example: "Show review-requested GitHub PRs, highlight old requests, and
open a PR when clicked. Let me choose how many rows to show."]

First, learn the current BarShelf widget API instead of guessing it:
1. Run `barshelf agent-spec` and treat its output as the source of truth.
2. If that command is unavailable, read `docs/AGENTS.md` in the BarShelf repo:
   https://github.com/Open330/barshelf/blob/main/docs/AGENTS.md
3. For script widgets, inspect the typed SDK in `sdk/mod.ts`:
   https://github.com/Open330/barshelf/blob/main/sdk/mod.ts
4. When relevant, consult `docs/WORKFLOW.md`, `docs/SCRIPT-RUNTIME.md`, the JSON
   schemas under `schema/`, and two similar widgets under `widgets/`.

Then implement it end to end:
- Choose the least-powerful suitable layer: workflow first, exec for a command
  that emits a view tree, and script only for state, timers, or click handlers.
- Create the complete widget directory with `widget.json`, its entry file, and
  a README explaining setup, settings, requirements, and every permission.
- Use only supported UINode types and real SDK helpers. Do not invent APIs.
- Declare the smallest exact permission/command/host allowlist possible. Treat
  private output as sensitive and provide useful empty, setup, and error states.
- Run `barshelf validate <widget-directory>` until it passes. For TypeScript,
  also run `deno check` and `deno fmt --check` with the local BarShelf SDK map.
- Install the local widget with `barshelf install <widget-directory>` after it
  validates, then tell me where it was installed and how to configure it.
- Finish by summarizing the files created, data sources, refresh behavior,
  interactions, settings, permissions, requirements, and verification results.
```

The compact API bundle behind `barshelf agent-spec` is also available as
[the agent authoring spec](docs/AGENTS.md). The [typed SDK](sdk/mod.ts) is the
reference for `barshelf.*`, `ui.*`, `action.*`, storage, secrets, timers,
notifications, and host-mediated command execution. Workflow expressions and
sources are documented in [Workflow DSL](docs/WORKFLOW.md); manifest fields and
native UINode actions are covered by [Widget Spec](docs/WIDGET-SPEC.md).

### By hand

A widget is a folder with a `widget.json`:

```jsonc
{
  "$schema": "https://barshelf.jiun.dev/schema/widget-0.1.json",
  "schemaVersion": 1,
  "id": "dev.example.docker-ps",
  "name": "Docker",
  "icon": "shippingbox",
  "bucket": { "group": "Dev", "size": "M" },
  "entry": { "kind": "exec" },
  "source": { "kind": "exec", "command": ["docker", "ps", "--format", "json"], "output": "viewtree" },
  "refresh": { "onOpen": true, "interval": 30 },
  "permissions": { "exec": [{ "command": "docker", "allowedArgs": [["ps", "--format", "json"]] }] }
}
```

Drop it in `~/Library/Application Support/barshelf/widgets/` (hot-reloaded), or
install straight from a repo:

```bash
barshelf install https://github.com/Open330/aas       # GitHub repo
barshelf install ./MyWidget.mbw                        # packed archive
barshelf install ./battery.5m.sh                       # xbar / SwiftBar plugin, or its GitHub address
open "barshelf://install?url=…"                   # deep link (README badge)
```

### `barshelf` — the widget CLI

```bash
barshelf new my-widget --kind workflow   # scaffold from a template
barshelf validate ./my-widget            # check manifest + workflow
barshelf pack ./my-widget -o my.mbw      # zip a distributable bundle
barshelf install <url|path>              # install from repo / archive / deep link
barshelf list                            # installed widgets
```

`bsf` is the same CLI as a shorter alias.

Reference: **[docs/CLI.md](docs/CLI.md)**.

## Documentation

| Doc | Contents |
|---|---|
| [Getting Started](https://barshelf.jiun.dev/guides/start-here/) | Install, first shelf ([longer guide in Korean](docs/GETTING-STARTED.md)) |
| [Install](docs/INSTALL.en.md) | Release install, `barshelf`, source build, troubleshooting ([한국어](docs/INSTALL.md)) |
| [Installing Widgets](docs/INSTALLING-WIDGETS.md) | Installing from a GitHub URL, archive, deep link, or the CLI (in Korean) |
| [Dock](docs/DOCK.md) | The optional BarShelf Dock, profiles, and Apple Dock switching |
| [Automation](docs/AUTOMATION.md) | Keyboard and window extensions, Hammerspoon and Karabiner import |
| [Widget Spec](docs/WIDGET-SPEC.md) | `widget.json`, UINode nodes, actions, refresh, permissions (in Korean) |
| [Agents](docs/AGENTS.md) | Self-contained widget-authoring spec for LLM agents (also `barshelf agent-spec`) |
| [Workflow DSL](docs/WORKFLOW.md) | Sources, transforms, interpolation, built-ins, `forEach` (in Korean) |
| [Script Runtime](docs/SCRIPT-RUNTIME.md) | Deno JSON-RPC protocol, `barshelf.*` SDK, sandboxing (in Korean) |
| [Publishing](docs/PUBLISHING.md) | Repo layout, install badges, registry submission (in Korean) |
| [Registry](docs/REGISTRY.md) | The curated gallery index and how to list a widget (in Korean) |
| [CLI](docs/CLI.md) | CLI reference (in Korean) |
| [Privacy](docs/PRIVACY.md) | Local data, widget permissions, network access, support contact |

JSON Schemas: [`widget-0.1.json`](schema/widget-0.1.json) ·
[`uinode-0.1.json`](schema/uinode-0.1.json) ·
[`workflow-0.1.json`](schema/workflow-0.1.json) ·
[`registry-0.1.json`](schema/registry-0.1.json).

## Design principles

- **Zero runtime dependencies** — pure Swift / AppKit / SwiftUI. Deno is optional, script-only.
- **Process isolation is the trust boundary** — third-party widget code never runs in the app process.
- **Declare → approve → enforce** — permissions are shown and approved on first run, then enforced with an audit log.
- **The UI never blanks** — last-good render is always kept; failures show a banner, not an empty popup.

## Build from source

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build   # dev
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test    # full test suite
bash scripts/build_app.sh                                              # dist/BarShelf.app + dist/barshelf + dist/bsf
```

The package splits into:

- `MenubucketCore` — models, manifest/workflow parsing, schedule policy. UI-free and tested.
- `BarShelfAutomation` — the keyboard and window extension engine (event tap, key remaps, script runner, Hammerspoon/Karabiner import). No views; it does not depend on the app.
- `BarShelfDock` — the Dock's state and actions: profiles, Apple Dock switching, launching, profile hotkeys. No views.
- `BarShelfBuilder` — the visual builder's model: sources, displays and the manifest it writes. No views.
- `MenubucketApp` — the app itself as a library: AppKit shell, SwiftUI renderer, runtime. It also holds every page and panel of the features above. The `barshelf-app` executable is a one-line `main.swift` on top of it.
- `barshelf` and `bsf` — the standalone CLI.
- `barshelf-media` — a development tool that records the landing page's videos and stills from the real views. It is not part of BarShelf.app.

## License

MIT © Jiun Bae — see [LICENSE](LICENSE).
Work by others that BarShelf includes is listed in [docs/THIRD-PARTY-NOTICES.md](docs/THIRD-PARTY-NOTICES.md).

<div align="center">
<sub>Built with <a href="https://claude.com/claude-code">Claude Code</a></sub>
</div>

---
<p align="center"><sub>Part of <a href="https://github.com/Open330">Open330</a> · open source tools for AI-agent workflows · <a href="https://open330.github.io">open330.github.io</a></sub></p>
