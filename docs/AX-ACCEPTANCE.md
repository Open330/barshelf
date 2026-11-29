# BarShelf accessibility acceptance

Use an unlocked Mac test login with the signed release candidate and fixture widgets. Enable **Settings ▸ Menu Bar ▸ Cluster** and promote System and a second widget such as Today. Give the compiled AX helper Accessibility access in this login. The helper never requests access or changes system settings.

```sh
xcrun swiftc scripts/ax-acceptance.swift -o /tmp/barshelf-ax
/tmp/barshelf-ax dump
```

Run the helper in the authorized GUI session. For SSH automation, use the signed-in test user's GUI session and run as that user. The helper targets the single running `com.barshelf.app`, skipping the automation helper process (`barshelf-app automation-helper`) that shares its bundle identifier. To target another BarShelf build with a `com.barshelf.` bundle identifier prefix, pass `--pid PID` before the command. Output can contain values and labels from the test widgets.

- In the dump, find the BarShelf status item under `status/` and the visible popup or card under `window/`. Verify that each cluster chip has its own label, current value and press action. Check again after two live System refreshes.
- To open the shelf, press the main status item. Its label carries live readings and changes on every refresh, so match it by prefix: `press --prefix status/0 'BarShelf'`. A prefix needs at least three characters. To open a promoted card, press its chip. To exercise a card action, dump again and press the visible Refresh button. For each command use the path and exact label, title or description from the current dump. A chip or window can move between dumps.

```sh
# Examples only. Substitute the paths and labels from your dump.
/tmp/barshelf-ax press status/0/1 'System' AXPress
/tmp/barshelf-ax dump
/tmp/barshelf-ax press window/0/0/1 'Refresh System' AXPress
```

While a menu is open (the popup's ⋯ menu, the **⌘L** reading picker), `dump` lists it under `menu/`, and its items can be pressed by path like any other element.

The helper supports action names exported by the public AX client API. Use VoiceOver's Actions menu to verify custom actions that are absent from the AX action list.

## Attended pass

1. With VoiceOver off, open the shelf from the configured global shortcut. Press **⌘L** and check that **⋯ ▸ Menu Bar ▸ Menu Bar Readings…** opens the same picker. Use arrows and Return to open a reading, and Escape to close it. In Cluster, use ← and → between cards. Try Escape in the picker itself and repeat the shortcut in Text and Items with a shared reading and a separate item.
2. With VoiceOver on, enter the real status item and focus a System chip across two refreshes. Check that focus stays on the chip, that readings are understandable, and that speech does not interrupt navigation. Open its card, read the summary and children, invoke Refresh, and check where focus lands on Escape.
3. At **Extra Large** and minimum popup width, open a temporary permission-requiring widget in English and Korean. In the collapsed and expanded states, read the reason before either decision button. Deny, then choose Review Permissions and confirm that the reason and actions remain reachable. Use only the fixture's permissions.

Record the RC version, macOS version, locale and result for each step. AX snapshots show the tree and exported actions. The attended pass checks speech, focus and keyboard behavior.
