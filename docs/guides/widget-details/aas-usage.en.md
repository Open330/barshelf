## Prepare and run the first check

Install the aas CLI, then configure the coding-agent accounts whose usage you want to see. In Terminal, check that `aas usage --json` returns usage data. Add the widget in BarShelf and review the request to run `aas usage --json`.

The permission link shows the reviewed manifest for widget 0.4.0. It declares `aas usage --json` and the `AAS_BIN` environment variable. The installation link follows the publisher’s branch. Review the manifest from the actual install prompt if the publisher updates it.

## If BarShelf cannot find aas

Run `command -v aas` in Terminal to see where the binary is installed. The widget looks in these locations, in order.

1. The path configured in `AAS_BIN`.
2. `~/.local/bin/aas`, `~/bin/aas`, and `~/.cargo/bin/aas`.
3. The Homebrew locations `/opt/homebrew/bin/aas` and `/usr/local/bin/aas`.
4. The PATH available to BarShelf.

If your shell finds aas at a different path, install it in one of those locations or make `AAS_BIN` available to BarShelf. Choose **Retry** on an error card or **Refresh** from the card controls. If aas runs but no accounts appear, use the terminal command to check which accounts and data the CLI can see. [Workflow source for command discovery](https://github.com/Open330/aas/blob/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/workflow.json)

## Read the remaining quota and reset time

- Each meter shows the remaining percentage for its own usage window. For example, `usedPct: 25` displays `75% left`, and the bar shows 25% used. The header and menu-bar status show the lowest remaining percentage reported by aas (`worstRemainingPct`), rounded to a whole percent.
- `CACHED` means aas returned a saved reading for that account (`cached: true`). Check `fetchedAtMs` in the JSON for its fetch time, when available. Refresh runs `aas usage --json` again and aas can still return cached data.
- The `reset` countdown is calculated when the widget refreshes. It uses the meter’s future `resetMs`, in hours for less than 24 hours and days from 24 hours, rounded to one decimal place. For example, `reset 1.5d` means about 36 hours until the reported reset. A missing or elapsed reset time leaves the countdown blank.
- If `worstRemainingPct` is missing or null, the header shows `100% left` and the status shows `100%`. An account with no meters shows `No usage meters reported` and can appear alongside that summary. A meter with a missing or null `usedPct` also shows `100% left` because the workflow substitutes 0% used. Treat these fallback values as unknown.

Run `aas usage --json` to check `worstRemainingPct` and the account’s `cached`, `fetchedAtMs`, and `meters`. For the period you care about, look for an actual numeric `usedPct` and check its `resetMs`. Both timestamps are Unix milliseconds. If the meter or its value is missing, check the provider’s own usage page.

## Validate the two pinned files

Save the pinned [widget.json](https://raw.githubusercontent.com/Open330/aas/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/widget.json) and [workflow.json](https://raw.githubusercontent.com/Open330/aas/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/workflow.json) in the same folder with those exact filenames. The manifest’s `entry.main` points to `workflow.json`. To download and check them, run this from the directory where you extracted the [standalone CLI](/guides/cli/).

```sh
mkdir -p aas-usage
src=https://raw.githubusercontent.com/Open330/aas/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage
curl -fLsS "$src/widget.json" -o aas-usage/widget.json &&
  curl -fLsS "$src/workflow.json" -o aas-usage/workflow.json &&
  ./barshelf --version &&
  ./barshelf validate ./aas-usage
```

The published CLI returned `barshelf 0.7.45` and `valid: 1 widget(s) — .` with exit status 0.

## Validate against the official JSON schemas

The CLI checks both files with its built-in validator. For a separate JSON Schema check, pass the current official schemas explicitly to Ajv. The originals' `$schema` fields point to the old URLs `https://barshelf.dev/schema/widget-0.1.json` and `https://barshelf.dev/schema/workflow-0.1.json`. Using `-s` lets you validate the original files even if the old host is unreachable. [Widget schema](/schema/widget-0.1.json) · [Workflow schema](/schema/workflow-0.1.json)

With Node.js and npm installed, run this from the same directory.

```sh
schema=https://barshelf.jiun.dev/schema
curl -fLsS "$schema/widget-0.1.json" -o widget-0.1.json &&
  curl -fLsS "$schema/workflow-0.1.json" -o workflow-0.1.json &&
  npx --yes ajv-cli@5.0.0 validate --spec=draft7 --strict=false \
    -s widget-0.1.json -d aas-usage/widget.json &&
  npx --yes ajv-cli@5.0.0 validate --spec=draft7 --strict=false \
    -s workflow-0.1.json -d aas-usage/workflow.json
```
