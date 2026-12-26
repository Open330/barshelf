# Keyboard and window extensions

BarShelf can replace the keyboard and window-navigation portion of a
Hammerspoon setup. Open the BarShelf window's **Automation** page, import your configuration,
review the script, and save it. Grant **Accessibility** access, quit Hammerspoon,
and enable the extension. An enabled extension starts with BarShelf; turning it
off immediately unregisters its shortcuts and keyboard event tap.

No additional runtime is required. Extensions use macOS
[JavaScriptCore](https://developer.apple.com/documentation/javascriptcore),
with native Carbon shortcuts, Quartz keyboard remapping, and Accessibility
window actions. These are app extensions, separate from widget scripts and
widget permissions. Use the regular, non-sandboxed BarShelf distribution for
system-wide keyboard and window control.

## Importing existing settings

**Import Settings → Hammerspoon** reads `~/.hammerspoon/init.lua`.
**Import Settings → Karabiner-Elements** reads
`~/.config/karabiner/karabiner.json` (or `$XDG_CONFIG_HOME/karabiner/karabiner.json`).
**Choose File…** accepts another `.lua` profile, Karabiner `.json`, or a `.js` extension.
Import creates an editor draft; it does not execute window actions, enable the
extension, overwrite the original file, or stop Hammerspoon.

The Lua importer supports the navigation profile composed of:

- `INTERNAL_TYPES` and `MAP` tables for Fn + letter → arrow mappings;
- `safeBind` callbacks calling `moveMouseToScreen`, `moveWindowToScreen`, or
  `rotateWindowFocus`;
- the associated Fn taps/watchdog, screen helpers, and spatial window-cycle
  helper from the supported profile in `HammerspoonImporter.referenceSource`.

Modifier lists, shortcut keys, screen numbers, keyboard types, and arrow
mappings can differ from the example. Comments, whitespace, and simple quote
style changes are accepted. The importer checks the remaining Lua code against
the supported helper implementations. Extra APIs, changed helper behavior,
Spoons, or other arbitrary Lua code cause an error **before anything is
imported**. This is a profile migration tool, not a general Lua interpreter or
transpiler. Custom behavior can be written in JavaScript using the API below.
Lua startup log messages and diagnostic binding labels are replaced by the
host's status messages; the watchdog is implemented natively.

Imported settings preserve the configured keyboard types. Type `91` is the
identifier in the current internal-keyboard profile, not a universal hardware
detector. Physical letter keys work across English and Korean input sources;
`ㅑ/ㅓ/ㅏ/ㅣ` aliases resolve to the same keys as `i/j/k/l`.

### Karabiner-Elements

Import accepts a full configuration (the selected profile), a complex-modifications
rules file, or one exported rule. It converts global `simple_modifications` and
`basic` key-to-key manipulators to native `barshelf.remapKeys` rules. Letters,
digits, arrows, Escape, Tab, Return, Space, deletion and navigation keys are
supported. Modifier matching accepts `command`, `control`, `option`, `shift`,
`fn`, and `caps_lock`; optional `any` preserves additional modifiers. Mandatory
modifiers are removed from output, matching Karabiner semantics.

Rules apply to **all keyboards**. Device/app/input-source conditions, left/right
modifier distinctions, modifier-key outputs (including Hyper), function/media
keys, key sequences, shell actions, variables, tap/hold actions, output modifiers,
and chained mappings are not supported. Such behavior rejects the entire import
with an error identifying its location. Nonempty device settings, function-key
tables and custom parameters in a selected full profile also reject import;
export a supported rules file separately to migrate only those rules.

For a full configuration with a function-key table, **Import Settings → Karabiner
Key Mappings Only…** provides an explicit alternative: review the warning, choose
the JSON file, and inspect the generated draft. This excludes function/media-key
customizations and reports that omission in both the summary and script comment.
After quitting Karabiner those keys follow native macOS behavior, which may differ
from the original configuration. Other unsupported behavior still rejects the
import. The normal Karabiner import continues to reject partial migration.

Import produces an editor draft and **replaces**, rather than merges with, the
saved extension when applied. Disable the matching Karabiner rules before enabling
the replacement. The importer never alters the original tool or configuration.
Other tool converters can be added through `AutomationImporter`; their native
export formats are not yet supported.

## JavaScript API

```javascript
barshelf.remapFn({
  keyboardTypes: [91],
  keys: {i: "up", j: "left", k: "down", l: "right"}
});

hs.hotkey.bind(["alt", "shift"], "i", () => moveMouseToScreen(2));
hs.hotkey.bind(["alt", "shift"], "u", () => moveMouseToScreen(1));
hs.hotkey.bind(["ctrl", "alt", "shift"], "i", () => moveWindowToScreen(2));
hs.hotkey.bind(["ctrl", "alt", "shift"], "u", () => moveWindowToScreen(1));
hs.hotkey.bind(["alt", "shift"], "j", () => rotateWindowFocus("backward"));
hs.hotkey.bind(["alt", "shift"], "k", () => rotateWindowFocus("forward"));
```

| API | Behavior |
| --- | --- |
| `barshelf.bind(modifiers, key, callback)` | Register a global shortcut. `hs.hotkey.bind` is an alias. Up to 64 registrations; duplicate combinations are rejected. |
| `barshelf.remapFn({keyboardTypes, keys})` | Declare one set of physical Fn mappings. Supports letter keys → `up`, `down`, `left`, `right`. Other modifiers and key repeat are retained. |
| `barshelf.remapKeys(rules)` | Up to 128 ordered physical key-to-key rules on all keyboards. Each rule has `from`, `to`, and optional `mandatory`/`optional` modifier arrays. Use either this API or `remapFn` in one extension. |
| `barshelf.moveMouseToScreen(index)` | Move the pointer to the screen center and focus its first titled window in front-to-back order. |
| `barshelf.moveWindowToScreen(index)` | Move the focused window, preserving proportions within usable screen bounds. |
| `barshelf.rotateWindowFocus(direction)` | Cycle titled visible windows on the focused window's screen, ordered top-to-bottom then left-to-right; center the pointer in the new window. `direction` is `"forward"` or `"backward"`. |
| `barshelf.selectNextInputSource()` | Switch to the next enabled keyboard input source on key-down, while the system ⌘Space "Select next source" commits only when ⌘ is released. When that system shortcut is set to a key with no modifier (for example F18, if that key is unused on your keyboard), BarShelf sends that key and macOS switches itself, then checks whether the input-source ID changes while the same app remains focused; when no modifier-less shortcut is configured it selects the source directly with a warning about focused-app limitations, which with Korean, Japanese, or Chinese input methods sometimes changes the menu bar but not the focused app. Recommended: assign "Select next source in Input menu" an unused modifier-less key, then bind ⌘Space here. The Automation page warns while a binding and an enabled macOS shortcut share keys. |
| `barshelf.log(message)` | Display a callback diagnostic in extension settings. |

The three window-action functions also have global aliases with the same names,
so converted callbacks remain close to their Lua equivalents. Modifiers accept
`cmd/command`, `ctrl/control`, `alt/opt/option`, and `shift`. Shortcut keys use
BarShelf's existing key grammar: letters, digits, space, return, and tab.

For example, a Karabiner-style Fn mapping with Shift selection preserved:

```javascript
barshelf.remapKeys([
  {from: "i", to: "up_arrow", mandatory: ["fn"], optional: ["any"]}
]);
```

Rules run in order; the first match wins. Mandatory modifiers are removed from
output while optional modifiers remain. Held-key repeat and key-up retain the
original target even if modifiers are released first. Modifier keys themselves
cannot be remapped by this API.

Register shortcuts/remaps at the top level. Invoke window actions and logging
inside callbacks. JavaScript closures retain state until reload. There is no
Node.js, browser DOM, `require`, shell execution, network API, or general `hs`
module system. Import/save evaluates trusted JavaScript to collect registrations;
like other in-process scripting, unbounded loops must be avoided.

## Permissions, displays, and recovery

Accessibility access is required to enable the extension. **Allow in
Accessibility…** opens System Settings ▸ Privacy & Security ▸ Accessibility
with a small panel beside it: drag the BarShelf icon from the panel into the
list and turn it on. The panel notices when macOS allows BarShelf and starts an
extension saved as enabled. If BarShelf is listed and on but still not
allowed (an old copy of the app was added), remove it with − and drag it in
again. `barshelf accessibility` (or `open barshelf://accessibility`) opens the
same panel, so a Mac set up over ssh needs only the drag.

From macOS 27.3 the page is called **System & App Protection Override**, takes no
dropped app, and asks which apps BarShelf may control. The panel lists the steps:
add BarShelf with **+**, click **Choose Apps**, add the apps whose windows you
want to move or focus, change **Ask First** to **Always**, then **Done**. BarShelf
does nothing in an app you did not add: a window action on it says which app to
add, macOS asks about it once (again after the extension restarts, if you still have
not allowed it), and `rotateWindows` passes over its windows. To add or change an
app later, click ⓘ next to BarShelf in the list.

Key remapping (`remapFn`, `remapKeys`) does not work with chosen apps: macOS sends
BarShelf no keys, even with Input Monitoring on. It needs **Override System
Protections** instead of **Choose Apps**, which lets BarShelf read and control
everything on the Mac. To change an existing entry, remove it with − and add it
again, then turn the extension on again. Settings says so while a running extension
has remaps macOS does not allow. Shortcuts work either way, except on BarShelf's own
windows, which System Settings does not offer to add.

`selectNextInputSource()` does not switch with chosen apps either: macOS drops the key
BarShelf sends, and selecting the source directly would leave the focused app typing
in the old language. BarShelf marks its menu bar icon and Settings says why. Allow the
whole Mac, or let macOS switch by itself: remove the shortcut from your script, then give
its keys to **Select next source in Input menu** (Keyboard Shortcuts ▸ Input Sources).
While the script still binds those keys, macOS's shortcut does not get them.
If that is all the script does, turn the extension off instead.

If keyboard event tap creation fails, BarShelf
reports it; follow any Input Monitoring request from macOS and restart the app.
Permission cannot be granted by an extension itself.

Screen numbers are **1-based**, primary first. Settings lists the current screen
names and display IDs. Numbers can change after connecting displays; check the
list when migrating. A missing screen or absent focused window is a no-op.
Fullscreen windows must leave fullscreen before being moved. Apps that reject
Accessibility movement/resizing report an error in extension settings.

The host uses public AX window attributes and Quartz on-screen bounds to match
visible windows without requesting screen recording. Unusual apps whose AX
bounds differ from their Quartz bounds may be omitted from focus cycling.

Fn remapping runs natively without executing JavaScript on the keyboard event
tap. Key-up still reaches the remapped arrow when Fn is released first. The tap
is re-enabled after timeout, and a 30-second watchdog plus wake notifications
recover disabled monitoring and recreate missing or invalid event taps. If
recovery fails, the active indicator is cleared and the error is reported;
saved enabled intent remains available for the next launch. Disable/reload cleans up held arrows, event taps,
shortcut registrations, and observers.

Save & Reload validates a candidate first. Registration or persistence failure
restores the previous extension where possible, and reports any restoration
failure. A conflicting shortcut never appears as successfully enabled.
The existing popup shortcut uses a separate event signature.

The editor keeps your draft while you move to other pages of the BarShelf
window, and an **Unsaved changes** mark shows next to the buttons when the
draft differs from the saved script. Only **Save Script** (or **Save & Reload**
while the extension runs) applies the draft. **Enable Keyboard & Window
Extension** runs the saved script, not the draft; **Revert Draft** goes back to
the saved script.

Source and enabled state are written atomically to
`~/Library/Application Support/barshelf/automation.json` (the same app-support
root used by the host). **Export…** writes the editor draft to a `.js` file.

## The helper process

In the installed app the extension does not run inside BarShelf itself. BarShelf
starts its own executable a second time (`barshelf-app automation-helper`) and
the extension runs there, so a busy, crashed or restarting app does not take
your keys with it. Activity Monitor therefore shows two BarShelf processes
while the extension is on.

- It is the same signed program, so the Accessibility permission you gave
  BarShelf covers it. There is nothing extra to allow.
- Quitting BarShelf stops the helper. If BarShelf goes away without quitting (a
  crash, a force quit), the helper keeps the extension running and opens
  BarShelf again, at most three times in ten minutes. To stop everything, quit
  BarShelf normally or turn the extension off.
- If the helper itself exits, BarShelf starts it again. After five failures in
  a minute it stops trying and the Automation page says so.
- The key remaps run on a thread that does nothing else, so typing does not
  wait for anything BarShelf is drawing.

The two talk through `automation-request.json` and `automation-status.json` in
`~/Library/Application Support/barshelf/`; neither file holds anything but the
script and its state.

## Verification

```sh
swift test --filter 'AutomationTests|KarabinerImporterTests|HotkeySupportTests'
BARSHELF_IMPORT_LUA="$HOME/.hammerspoon/init.lua" swift test --filter AutomationTests.testActualHammerspoonFileWhenRequested
BARSHELF_SHOT_DIR=/tmp swift test --filter AutomationTests.testRenderExtensionSettingsWhenRequested
```

After granting Accessibility on a signed build, verify on the actual hardware:
Fn I/J/K/L in English and Korean, key repeat, Shift+Fn selection, releasing Fn
before the letter, external-keyboard exclusion, both monitor moves, window-cycle
wraparound, sleep/wake recovery, and disabling the extension. Automated tests
cover conversion, JavaScript callbacks/errors, remap state, geometry, and
persistence; they do not grant TCC permission or simulate these hardware checks.

### Input-source switching feedback

The extension's **Active** state means that its keyboard handler is running.
It does not promise that macOS or the focused app accepted an input-source
change. After a requested switch, BarShelf checks the source ID at 50, 150
and 400 ms, stopping as soon as it observes a change. These checks do not run
while idle. “Input source changed” reports the system source ID, not verified
text composition in the focused app.

If the shortcut preference domain cannot be read, BarShelf reports that failure
instead of silently substituting direct input-source selection. It does not
trust a possibly stale plist file as a replacement for the live system table.
An explicitly empty or disabled table remains the user's setting; direct
selection is retained with a warning that some apps may keep the old language.
An unchanged source after a relay produces a warning without retrying or sending
another switch. A new request cancels earlier checks; disabling/reloading the
extension cancels pending checks. Changing the focused app ends verification
without attributing the other app's remembered language to the request.

The Automation page shows input-switching failures separately from other
shortcuts, and the menu-bar attention dot makes the warning discoverable while
the settings window is closed. Check Keyboard Shortcuts → Input Sources and
ensure at least two sources are enabled. If multiple macOS settings appear
missing, logging out and back in or restarting the Mac can restore the system
preference service. BarShelf does not restart that service, rewrite system
shortcuts, or collect typed characters automatically.
