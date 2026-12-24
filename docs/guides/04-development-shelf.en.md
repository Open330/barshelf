# Set up a development shelf

Set up a Developer page to check GitHub’s service health, a local checkout, and reviews waiting for you. Start with GitHub Status, then add the cards whose data you want.

## Set up the Developer page

1. Open the BarShelf popup and choose **Add Widget…**. Find **GitHub Status** in the gallery and add it. See [Start here](/guides/start-here/) for the basic setup.
2. The three gallery widgets default to **Developer**. If the GitHub Status card is on another page, right-click it and choose **Move to Page → Developer**. If **Developer** is missing from that menu, choose **Move to Page → New Page…**, enter `Developer`, and click **Move**. Use the page dots at the bottom of the popup to open **Developer** when there are multiple pages.
3. Add **Project Status** and **Developer Inbox** as needed. Move them to **Developer** if they appear elsewhere. Review each card’s permission request separately. Leaving Inbox unapproved still lets approved GitHub Status and Project Status cards work. GitHub Status can run without Deno or GitHub CLI. Project Status can read a local checkout while you’re offline.

### GitHub Status

[GitHub Status](/widgets/github-status/) shows GitHub’s overall service status and unresolved incidents. It needs HTTPS access to `www.githubstatus.com` and works without a GitHub account. The incident alert is off by default. Turn it on in widget settings and allow notifications to get an alert when the status leaves OK.

On the first successful refresh, look for the current service description and a status badge. When GitHub is healthy, the card shows **All Systems Operational** with an **OK** badge. BarShelf may ask for macOS notification access when you approve the card. You can decline the macOS prompt and still read the status on the card.

If the card reports that you’re offline, reconnect and choose **Try Again**. If the service is rate-limiting requests, wait for the next refresh. Open the public status page from the card header to check the service directly.

### Project Status

[Project Status](/widgets/project-status/) shows the current branch or detached commit, the number of changes, upstream counts as of the last fetch, and the latest commit. In BarShelf 0.7.48 or later it runs without Deno, using the git from Xcode’s Command Line Tools. In widget settings, use the **Project directory** picker to select your checkout. Its command permission covers three fixed `/usr/bin/git` calls that read status, the latest commit, and the `origin` URL.

After selecting a checkout and granting access, look for its branch or detached commit and **Clean** or a change count. The count is `git status` entries, not files: a new folder Git doesn’t track yet counts as one change however many files it holds, and the card notes **A new folder counts as one**. Run `git status --untracked-files=all` in Terminal to list every file. A checkout with commits also shows the latest commit subject and short hash. A repository without an upstream can still load and shows **No upstream**.

If the checkout moved or the card can’t find a Git repository, pick the checkout again. If Git needs Apple’s Command Line Tools, run `xcode-select --install` in Terminal, then choose **Try Again**.

### Developer Inbox

[Developer Inbox](/widgets/developer-inbox/) shows review requests and unread GitHub notifications. It needs GitHub CLI (`gh`); in BarShelf 0.7.48 or later it doesn’t need Deno. Run `gh auth login` in Terminal, then approve the widget’s command permission for two fixed `gh` queries. They reuse your CLI session, so you can leave tokens out of the widget. Alerts for new review requests are off by default and need notification permission when enabled.

A successful refresh shows **Review requests** and **Unread** counts and lists any returned items. `gh` returns at most 10 review requests and 30 notifications; when a list is full, its count and the menu bar add `+` (for example `10+`). With **Show GitHub notifications** on, **Inbox zero** means both queries succeeded and returned no items. With it off, the card skips the notification query, shows **Unread 0**, and can show **Inbox zero** as soon as there are no review requests.

**Partial results** means the review query succeeded and the GitHub notification query failed. The review results are available, and **Unread 0** is a fallback for the failed query. Refresh to retry. If the review query fails, the card shows an error for the cause.

If Inbox can’t find `gh`, install GitHub CLI. If it reports a sign-in problem, run `gh auth login` again and choose **Try Again**. Reconnect if you’re offline, or wait for the next refresh if GitHub is rate-limiting requests. If you denied access, open **Settings → Privacy** to change that widget’s decision. For more recovery steps, see [Permissions and troubleshooting](/guides/permissions-and-troubleshooting/).

To connect a public JSON service and choose what its card displays, try [Build a BarShelf widget](/guides/build-a-widget/).
