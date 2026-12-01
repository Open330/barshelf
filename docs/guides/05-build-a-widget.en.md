# Build a BarShelf widget

Connect GitHub’s public status API in the Widget Builder and choose the field your card displays.

To follow the Builder screens for v0.7.45, get the [BarShelf v0.7.45 app ZIP](https://github.com/Open330/barshelf/releases/download/v0.7.45/BarShelf-0.7.45-arm64.zip). For everyday use, [Start here](/guides/start-here/) points to the latest app release, which can change. For the Terminal workflow, go directly to [Install the CLI and package a widget](/guides/cli/).

## Connect a public JSON service

### Fetch the public status

From Terminal, you can check the endpoint before opening BarShelf.

```sh
curl -fsS https://www.githubstatus.com/api/v2/status.json
```

### Example JSON response

The endpoint returned HTTP 200 and JSON when checked. The excerpt below shows the two status fields. The description and indicator can change with GitHub’s service health.

```json
{
  "status": {
    "indicator": "none",
    "description": "All Systems Operational"
  }
}
```

### Set up the card

1. In the BarShelf popup, choose **Add Widget…**, then **Create Widget…** in the gallery.
2. Under **Data Source**, select **HTTP JSON**. Enter `https://www.githubstatus.com/api/v2/status.json` in **HTTPS JSON endpoint**, leave **Headers (optional)** empty, and click **Fetch preview**. Wait for **JSON ready**, check that the response contains `status.description`, then click **Continue**.
3. Under **Display**, choose **Single value**. The **Value field** menu lists top-level keys such as `page` and `status`. In **Or type a custom field path**, enter `status.description`. In **Caption (optional)**, enter `GitHub service status`. **Live preview** should show the returned description above the caption, for example **All Systems Operational** above **GitHub service status**.
4. Click **Continue**. Under **Name & placement**, enter `GitHub Status API` as the **Widget name**, pick a **Page**, and click **Create → Show in Popup**. When the new card asks for permission, review and allow network access to `www.githubstatus.com`. The saved card needs only that host permission. After the first successful refresh, check that it shows the current description and your caption.

### Diagnose a failed preview or refresh

- If **Fetch preview** fails, check the exact HTTPS URL and your connection, then run the curl command again. An HTTP error or an HTML sign-in page cannot supply the expected JSON. For a timeout or HTTP 429, wait before retrying.
- If the fetch succeeds but the value is blank, check the path. To practice, temporarily enter `status.descripton` and watch the value disappear from the preview. Restore `status.description` before creating the card.
- If the preview works but the saved card is waiting for approval, check the card’s prompt. If you denied it, select **Allow** for the widget in **Settings → Privacy**, then use the card’s **Refresh** action. [Permissions and troubleshooting](/guides/permissions-and-troubleshooting/#restore-access-en)

### Services that require sign-in

In v0.7.45, **HTTP JSON** makes an HTTPS GET and accepts fixed request headers. Header values are saved in plain text in `workflow.json`. Keep API tokens and passwords out of those fields. If the service has a signed-in CLI that emits JSON, choose **Run a command** as the data source and approve the required command. Developer Inbox also reuses a signed-in CLI session. For a custom sign-in or token refresh flow, author a script widget that uses an approved client command for network calls and the Keychain-backed SDK API for any secrets it manages. [Developer Inbox](/widgets/developer-inbox/) · [v0.7.45 authoring spec](https://github.com/Open330/barshelf/blob/v0.7.45/docs/AGENTS.md#6-script-layer-deno--barshelf-sdk)

## Make a local text card

1. In the BarShelf popup, choose **Add Widget…**, then **Create Widget…** in the gallery.
2. Under **Data Source**, select **Static text** and type `Review the release checklist` in the **Text** field. Click **Continue**.
3. On **Display**, check that your sentence appears in the **Live preview**, then click **Continue** again.
4. Under **Name & placement**, enter `Release Note` as the widget name and choose a **Page**. Click **Create**, then **Show in Popup** to find the card on your shelf.

Static text stays local. This example needs no network, command, or folder access. Choose **Show in Finder** after creation to see the generated `widget.json` and `workflow.json`. If the name collides with an existing widget ID, change the name and try again.
