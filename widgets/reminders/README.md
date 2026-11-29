# Reminders

How many reminders you still have open, as one large number, and the next
three you have to do, so you can see what is due without opening the app.

## What it shows

- The count of incomplete reminders across all your lists, also available in
  the menu bar (the count only, never a title).
- The next three by due date, undated ones last: each title with Today,
  Tomorrow, its date, or Overdue (in the warning colour), and an Open
  Reminders button. With nothing left, it says so.
- When Reminders cannot be read, says why instead of showing 0: a button to
  the Automation settings when macOS refused access, or a retry when Reminders
  was too slow to answer.

## Permissions and refresh

The widget runs one fixed `osascript` (JavaScript for Automation) script that
asks Reminders for the count and the title and due date of the next three, and
passes your language for the date labels. The first time it runs, macOS asks whether BarShelf
may control Reminders; approve it once in the Automation prompt. You can change
that later in System Settings › Privacy & Security › Automation.

The widget reads the count and the titles and due dates of the next three,
never notes or anything else. Because titles are personal, its output is
marked sensitive: it is never written to logs or the render cache, and the
widget is not offered as a desktop widget. Updating from 0.2 asks you to allow
it again, since it now reads more than the count. It refreshes
every five minutes while visible and when your Mac wakes. Clicking it opens
Reminders.
