# Mac Alerts

Sends a notification when your Mac needs attention, and shows the current
readings on its card. It reads them natively: no command runs, and nothing
goes to the network.

## Alerts

| Alert | Notifies when | Default |
| --- | --- | --- |
| Low disk space | Free space on the startup disk is below 20 GB | On |
| High CPU load | The 5-minute load average reaches 100% of the CPU cores | Off |
| High temperature | The average CPU temperature reaches 95 °C | On |

Change each limit, or turn an alert off, in the widget's settings. A reading
your Mac does not report shows as "—" and never notifies.

Free space is what `df` reports. Finder can show more, because it also counts
space macOS would clear when needed.

## When it notifies

A notification is sent when a reading crosses its limit. If your disk is
already below the limit when you add the widget, the card shows it, but nothing
is sent until the reading recovers and crosses again. After a notification, the
same alert stays quiet for 6 hours (disk space) or 1 hour (the others), even if
the reading crosses its limit again in that time.

With the popup closed, the widget checks about every 4 minutes. It does not
check while BarShelf is closed, while the Mac sleeps, or while "pause when
closed" battery saving is on.

## Permissions

It asks to send notifications. **System** and **Sensors** show the same
readings without asking for anything.
