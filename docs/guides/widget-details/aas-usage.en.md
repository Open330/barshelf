## Prepare and run the first check

Install the aas CLI, then configure the coding-agent accounts whose usage you want to see. In Terminal, check that `aas usage --json` returns usage data. Add the widget in BarShelf and review the request to run `aas usage --json`.

The permission link shows the reviewed manifest for widget 0.4.0. It declares `aas usage --json` and the `AAS_BIN` environment variable. The installation link follows the publisher’s branch. Review the manifest from the actual install prompt if the publisher updates it. [BarShelf widget schema](/schema/widget-0.1.json).

## If BarShelf cannot find aas

Run `command -v aas` in Terminal to see where the binary is installed. The widget looks in these locations, in order.

1. The path configured in `AAS_BIN`.
2. `~/.local/bin/aas`, `~/bin/aas`, and `~/.cargo/bin/aas`.
3. The Homebrew locations `/opt/homebrew/bin/aas` and `/usr/local/bin/aas`.
4. The PATH available to BarShelf.

If your shell finds aas at a different path, install it in one of those locations or make `AAS_BIN` available to BarShelf. Choose **Retry** on an error card or **Refresh** from the card controls. If aas runs but no accounts appear, use the terminal command to check which accounts and data the CLI can see. [Workflow source for command discovery](https://github.com/Open330/aas/blob/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/workflow.json)

Each account shows the usage meters returned by aas. An account can have different periods or no usage data. If you have a local copy of the published widget files, run `barshelf validate <folder>` with the [v0.7.45 CLI](/guides/cli/) to check the manifest and workflow together.

[widget.json](https://raw.githubusercontent.com/Open330/aas/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/widget.json) · [workflow.json](https://raw.githubusercontent.com/Open330/aas/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/workflow.json)
