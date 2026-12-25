# BarShelf 0.7.51

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- A script widget that stops answering while it refreshes is stopped after 20 seconds and its card shows an error; the next refresh starts it again. It used to keep loading for good. Time spent on something the widget asked BarShelf for, such as a command that is still running, does not count.
- A script widget that stops reading its messages no longer holds up the other script widgets.
- Script widgets that repeat something on a timer pause while the screen is locked or the display is asleep, and catch up once when you are back. Timers set for one moment, such as the end of a focus session, still go off.
- When a settings file holds something this BarShelf does not know, such as a setting from a newer version you went back from, the file is copied next to the original as `<file>.unrecognized-<date>` before a save drops it. The copy is not put back by itself.
- A keyboard extension file BarShelf cannot read is no longer overwritten by the next change: it is set aside as `automation.json.corrupt-<date>`, and Settings says where. Permission records written by a newer BarShelf are copied before a save would drop them.
- Text you are still typing in a widget's settings, a Custom name, or a dock profile's name is saved when you quit BarShelf or update it from inside the app. It used to be lost.
- Typing a very long number into a widget's whole-number setting no longer quits BarShelf: digits past 9007199254740991 are not taken. A widget that sends an enormous countdown or time limit no longer quits it either. A number hundreds of digits long pasted into a decimal setting no longer stops settings from being saved.
- Pressing Cancel while an app update is being verified now stops it. The panel closed, but BarShelf was replaced and restarted anyway. Once the replacement has begun, Cancel is turned off.
- One-time codes and passwords you copy from BarShelf stay on this Mac: Universal Clipboard no longer offers them to your iPhone, iPad, or other Macs, where BarShelf could not clear them.
- Making a widget: `${HOME}` and other `${…}` in a command, script, header, or note reaches it as typed instead of failing the widget. After a test run the display follows the data until you pick one, so a script that prints one object no longer becomes a list that only shows an error. Editing the command drops the old test result.
- An unfinished widget in Create is still there after you look at another page or close the window. Rows of a command, script, or JSON widget no longer offer to open a file, which never worked for them.
- Rows of a widget that share the same id are all drawn as themselves, not as copies of one another.
- Undoing or redoing "Turn Off Widget", "Turn On Widget", or the same for a page now really starts or stops those widgets. Only the Shelf changed before: a widget turned off again kept running, and one brought back was not refreshed on its schedule.
- A one-time code, or anything else a widget copies for a limited time, is cleared from the clipboard when you quit BarShelf, lock the screen, or the Mac sleeps, as vault passwords already were. After quitting it used to stay there.
- Recording a shortcut no longer accepts Shift with a letter or number alone, which would take that character away from every app. A shortcut you already set that way is kept.
- Search no longer finds text a widget is hiding, and it now finds button titles and text inside a scrolling area. Return on a button that runs a command, or on a title several rows share, shows the widget and does nothing else.
- macOS 27.3 asks which apps BarShelf may control. The keyboard and window extension now shows the new steps instead of an icon to drag, which that version does not take. When a shortcut is about an app you have not allowed, the extension’s settings page names the app and where to add it, where nothing used to say why, and it no longer makes macOS ask again on every press. Key remapping needs more there: it works only if you let BarShelf control the whole Mac, and BarShelf now says so instead of showing remapped keys as active.
- The keyboard and window extension starts as soon as macOS allows BarShelf. It used to stay off, asking to be turned on again, until you turned it off and on or restarted BarShelf.
- When a command reports that a file is missing, the card usually says so and names it. It used to call the file a command to install.
