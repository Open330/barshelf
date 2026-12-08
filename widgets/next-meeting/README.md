# Next Meeting

See the next event from your calendars without opening Calendar. The widget
shows the event title, its calendar, time, time remaining, and location. When
the event has a Zoom, Google Meet, Teams, Webex, or Whereby link (or its own URL
field holds a link), a **Join** button appears. A meeting that has started stays
on the card, Join button included, as "Now · ends 10:30" until it ends. The menu
bar label is a short countdown ("in 15m", "Now").

## Setup

1. Add the widget and allow it to read your calendars (`permissions.calendar`).
2. The first time you open its card, macOS asks whether BarShelf may access
   your calendars. You can change that later in **System Settings → Privacy &
   Security → Calendars**.
3. Use widget settings to choose a 1–30 day search window and whether all-day
   events should be included.

BarShelf reads events itself through macOS (EventKit), in milliseconds and
without opening Calendar. It hands the widget only the nearest matching event.
The widget is marked sensitive: its output is never logged or written to the
render cache, and it is not offered as a desktop widget.

Versions before 0.3 asked Calendar over Apple Events (`osascript`) from a Deno
script. That took up to 30 seconds with many calendars, longer than the
script's 15-second limit.

## Files

- `widget.json` declares the permission, refresh behavior, and settings.
- `workflow.json` reads the `calendar` source and words the card and menu bar
  label in English or Korean.
