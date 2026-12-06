## Check a website and read the first result

1. Add **Site Monitor** from the BarShelf Gallery. Open the widget’s settings and enter an HTTP or HTTPS address in **URL to check**. Try the default `https://github.com` first.
2. Review the access requests. The widget checks the address with a command, uses macOS network information to detect when your Mac is offline, and stores the time of a failure locally.
3. After the next refresh, look for **Up** with the HTTP status and response time. The check is **Up** when curl exits successfully, HTTP returns 200–399 and the response time is within the threshold. **Slow** means the site responded but exceeded the threshold. **Down** means the site check failed from this Mac.

## Adjust a check or recover

- **Slow above (ms)** defaults to 1,000 ms. **Give up after (seconds)** defaults to 10 seconds. **Notify when it gets slow** is off by default. Review the widget’s notification permission and the macOS notification setting if you expect an alert.
- **Check URL** means the input needs an `http://` or `https://` address. Paste the full address in widget settings and refresh.
- **Offline** describes this Mac’s connection and leaves the site’s failure state unchanged. Reconnect the Mac and refresh before treating the site as down. If **Down** persists, open the same address in a browser and compare the result.
- **Host not found** or **Could not connect**. Check the host name and whether the server accepts connections from this Mac.
- **Timed out**. Try the URL from the same Mac. Raise **Give up after (seconds)** if the service normally responds slowly.
- **TLS error** or **Certificate error**. Check the hostname, system clock and server certificate. For an **HTTP** error, note the status code and check the server’s response for that exact URL.
