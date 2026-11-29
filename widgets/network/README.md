# Network

Live transfer rates from macOS network counters. The card leads with download
speed, followed by upload speed and the copyable local IP address. The first
sample shows “Measuring…” while the widget waits for a second counter reading.
Rates use decimal B/s, KB/s, MB/s, and GB/s.

## Settings

| Setting | Default | Effect |
|---|---|---|
| Menu bar shows | Speed | Download above upload in Text and Items, and download on the Cluster reading. Activity keeps the two-dot display in Text and Items. |
| Network interface | All interfaces | Measure every interface, or one of `en0`–`en5`. |

The widget uses the built-in `network` system source and refreshes every two
seconds while visible. Clicking the card opens Network settings.
