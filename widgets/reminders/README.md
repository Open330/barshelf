# Reminders

How many reminders you still have open, as one large number, and the next
three you have to do, so you can see what is due without opening the app.

## What it shows

- The count of incomplete reminders across all your lists, also available in
  the menu bar (the count only, never a title).
- The next three by due date, undated ones last: each title with Today,
  Tomorrow, its date, or Overdue (in the warning colour), and an Open
  Reminders button. With nothing left, it says so.
- When Reminders cannot be read, says why instead of showing 0: an Allow
  button before macOS has asked, or a button to the Reminders privacy settings
  when access was turned off.

## Permissions and refresh

BarShelf reads your reminders itself, through macOS's Reminders access
(EventKit), in a few milliseconds and without opening the Reminders app. The
widget declares `permissions.reminders`; the first time you open its card,
macOS asks whether BarShelf may access your reminders. You can change that
later in System Settings › Privacy & Security › Reminders.

The widget gets the count and the titles and due dates of the next three,
never notes or anything else. Because titles are personal, it is marked
sensitive: its output is never written to logs or the render cache, and the
widget is not offered as a desktop widget. Updating from 0.3 asks you to allow
it again, since it no longer runs a script but reads Reminders through macOS.
It refreshes every five minutes while visible and when your Mac wakes.
Clicking it opens Reminders.

Versions before 0.4 asked the Reminders app over Apple Events (`osascript`),
which took 9–17 seconds for two dozen reminders.
