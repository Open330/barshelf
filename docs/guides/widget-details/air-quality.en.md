## Check the air quality for your location

1. Add **Air Quality** from the Gallery and allow the connection to `air-quality-api.open-meteo.com`. The service receives your configured coordinates.
2. In widget settings, set **Place name**, **Latitude**, and **Longitude**. The default is Seoul at 37.57, 126.98. Latitude accepts −90 to 90 and longitude accepts −180 to 180. The coordinates determine the reading. The place name labels the card.
3. Reopen the shelf or refresh the widget. The card shows PM2.5 and PM10 in µg/m³ when the service has data for the chosen location.

The grade beside each concentration uses Korean PM thresholds. US AQI and EU AQI are separate air-quality index readings from Open-Meteo, each on its own scale.

## Set the PM2.5 alert

**Notify when PM2.5 is high** is on by default. **PM2.5 alert level (µg/m³)** defaults to 36 and accepts 5–300. The first reading sets the starting state. An alert can fire when the rounded PM2.5 reading goes from below the threshold to at or above it. Another alert requires a new crossing after the three-hour cooldown. To receive it, approve notifications in BarShelf and allow them in macOS. Turn off the widget’s notification switch if you only want the readings.

## If a reading is missing

- If the card asks you to check the location, enter valid coordinates in widget settings and refresh.
- If you are offline, reconnect and try again. If the service times out, wait and retry. When the service limits requests, wait for the next automatic refresh.
- If access is denied, open **Settings → Privacy** and choose **Allow** for this widget. [Permissions and troubleshooting](/guides/permissions-and-troubleshooting/)
