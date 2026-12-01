# Build a BarShelf widget

Connect GitHub’s public status API in the Widget Builder and choose the field your card displays. Use the BarShelf v0.7.45 app for the Builder exercise. The separate Terminal exercise creates and validates a widget archive with the v0.7.45 standalone CLI.

## Connect a public JSON service

From Terminal, you can check the endpoint before opening BarShelf.

```sh
curl -fsS https://www.githubstatus.com/api/v2/status.json
```

The endpoint returned HTTP 200 and JSON when checked. The excerpt below shows the two status fields. The description and indicator can change with GitHub’s service health.

```json
{
  "status": {
    "indicator": "none",
    "description": "All Systems Operational"
  }
}
```

1. In the BarShelf popup, choose **Add Widget…**, then **Create Widget…** in the gallery.
2. Under **Data Source**, select **HTTP JSON**. Enter `https://www.githubstatus.com/api/v2/status.json` in **HTTPS JSON endpoint**, leave **Headers (optional)** empty, and click **Fetch preview**. Wait for **JSON ready**, check that the response contains `status.description`, then click **Continue**.
3. Under **Display**, choose **Single value**. The **Value field** menu lists top-level keys such as `page` and `status`. In **Or type a custom field path**, enter `status.description`. In **Caption (optional)**, enter `GitHub service status`. **Live preview** should show the returned description above the caption, for example **All Systems Operational** above **GitHub service status**.
4. Click **Continue**. Under **Name & placement**, enter `GitHub Status API` as the **Widget name**, pick a **Page**, and click **Create → Show in Popup**. When the new card asks for permission, review and allow network access to `www.githubstatus.com`. The saved card needs only that host permission. After the first successful refresh, check that it shows the current description and your caption.

### Diagnose a failed preview or refresh

- If **Fetch preview** fails, check the exact HTTPS URL and your connection, then run the curl command again. An HTTP error or an HTML sign-in page cannot supply the expected JSON. For a timeout or HTTP 429, wait before retrying.
- If the fetch succeeds but the value is blank, check the path. To practice, temporarily enter `status.descripton` and watch the value disappear from the preview. Restore `status.description` before creating the card.
- If the preview works but the saved card is waiting for approval, check the card’s prompt. If you denied it, revisit that widget’s access in **Settings → Privacy**, then use the card’s **Refresh** action. [Permissions and troubleshooting](/guides/permissions-and-troubleshooting/)

### Services that require sign-in

In v0.7.45, **HTTP JSON** makes an HTTPS GET and accepts fixed request headers. Header values are saved in plain text in `workflow.json`. Keep API tokens and passwords out of those fields. If the service has a signed-in CLI that emits JSON, choose **Run a command** as the data source and approve the required command. Developer Inbox also reuses a signed-in CLI session. For a custom sign-in or token refresh flow, author a script widget that uses an approved client command for network calls and the Keychain-backed SDK API for any secrets it manages. [Developer Inbox](/widgets/developer-inbox/) · [v0.7.45 authoring spec](https://github.com/Open330/barshelf/blob/v0.7.45/docs/AGENTS.md#6-script-layer-deno--barshelf-sdk)

## Make a local text card

1. In the BarShelf popup, choose **Add Widget…**, then **Create Widget…** in the gallery.
2. Under **Data Source**, select **Static text** and type `Review the release checklist` in the **Text** field. Click **Continue**.
3. On **Display**, check that your sentence appears in the **Live preview**, then click **Continue** again.
4. Under **Name & placement**, enter `Release Note` as the widget name and choose a **Page**. Click **Create**, then **Show in Popup** to find the card on your shelf.

Static text stays local. This example needs no network, command, or folder access. Choose **Show in Finder** after creation to see the generated `widget.json` and `workflow.json`. If the name collides with an existing widget ID, change the name and try again.

## Create and package a workflow with the CLI

Download `barshelf-cli-0.7.45-arm64.tar.gz` from the [v0.7.45 release](https://github.com/Open330/barshelf/releases/tag/v0.7.45). The commands assume you saved it in `~/Downloads`. If you saved it elsewhere, substitute its full path in the `tar` command. Extract it into a fresh working directory and run the binary there as `./barshelf`.

```sh
practice_dir="$(mktemp -d "${TMPDIR:-/tmp}/barshelf-practice.XXXXXX")"
cd "$practice_dir"
tar -xzf "$HOME/Downloads/barshelf-cli-0.7.45-arm64.tar.gz"
./barshelf --version
```

After you see `barshelf 0.7.45`, run these commands in the same directory.

```sh
./barshelf new hello-shelf --kind workflow
./barshelf validate ./hello-shelf
./barshelf pack ./hello-shelf -o hello-shelf.mbw
./barshelf validate ./hello-shelf.mbw
```

- `new` creates `hello-shelf/widget.json` and `hello-shelf/workflow.json` and prints a line starting with `validate: OK`.
- Both explicit checks print `valid: 1 widget(s) — .`.
- `pack` prints `packed 3 file(s) →` followed by the path to `hello-shelf.mbw`. The archive contains the two JSON files and `manifest.sha256`.

The scaffold lists files in `~/Downloads` and declares read access to that folder in `widget.json`. The layout lives in `workflow.json`. If validation reports an error, fix the indicated file, validate the folder again, then repack and revalidate. Keep the `.mbw` output beside the widget folder.

To use `barshelf` from another folder in this Terminal session, run `export PATH="$practice_dir:$PATH"`.

### Optionally install and test

With BarShelf available, run `./barshelf install ./hello-shelf.mbw` from the same directory. Review the permission summary before confirming. A fresh install reports `done: 1 installed, 0 failed`. Find **Hello Shelf** in the BarShelf popup and allow its declared folder access when prompted. Refresh the card to check that it shows recent Downloads files or the empty state. This last check confirms what the installed widget actually displays.
