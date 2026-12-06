## Weather on the card and menu bar

- The card shows the configured place name and current temperature, rounded to a whole degree in Celsius or Fahrenheit.
- The condition and icon follow the WMO weather code. Clear and partly cloudy conditions use a night icon after dark.
- Add the widget to the menu bar for the current temperature and icon. Select the menu bar item to open the BarShelf popover. Clicking the widget card opens macOS Weather.

## Settings

| Setting | Default | Effect |
| --- | --- | --- |
| Place name | Seoul | The label shown on the card. |
| Latitude | `37.57` | Enter a latitude from −90 to 90. |
| Longitude | `126.98` | Enter a longitude from −180 to 180. |
| Temperature unit | Celsius (°C) | Choose Celsius or Fahrenheit. |

The coordinates select the queried location. Change the coordinates along with the place label when you move the widget to another city.

## Network access and troubleshooting

The widget sends coordinates and your unit preference to Open-Meteo over HTTPS at `api.open-meteo.com`. The public endpoint works without an account or API key. The card refreshes every 15 minutes while visible, and also on open or wake.

- **Check the location**. In widget settings, review the coordinate format and ranges, then save.
- If you are offline, reconnect and select **Try Again**. For a timeout or a service error, wait a moment before trying again. If Open-Meteo is limiting requests, wait for the next automatic refresh.
- If access is pending or denied, find Weather in **BarShelf Settings → Privacy** and select **Allow** when you want to enable it. [Permissions and troubleshooting](/guides/permissions-and-troubleshooting/)
