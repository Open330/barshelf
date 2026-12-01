# Set up a development shelf

Put three widgets on a Developer page so you can check GitHub’s service health, see the state of a local checkout, and find reviews waiting for you. Start with GitHub Status, then add Project Status and Developer Inbox as you set up their tools.

## Add the widgets

Open the BarShelf popup and choose **Add Widget…**. Find each widget in the gallery, add it to your shelf, and review the requested access when prompted. See [Start here](/guides/start-here/) for the basic setup.

### GitHub Status

[GitHub Status](/widgets/github-status/) shows GitHub’s overall service status and unresolved incidents. It needs HTTPS access to `www.githubstatus.com` and works without a GitHub account. The incident alert is off by default. Turn it on in widget settings and allow notifications to get an alert when the status leaves OK.

If the card reports that you’re offline, reconnect and choose **Try Again**. If the service is rate-limiting requests, wait for the next refresh. Open the public status page from the card header to check the service directly.

### Project Status

[Project Status](/widgets/project-status/) shows the current branch or detached commit, changed files, upstream counts as of the last fetch, and the latest commit. It needs Deno. In widget settings, use the **Project directory** picker to select your checkout. Its command permission covers three fixed `/usr/bin/git` calls that read status, the latest commit, and the `origin` URL.

If the checkout moved or the card can’t find a Git repository, pick the checkout again. If Git needs Apple’s Command Line Tools, run `xcode-select --install` in Terminal, then choose **Try Again**.

### Developer Inbox

[Developer Inbox](/widgets/developer-inbox/) shows review requests and unread GitHub notifications. It needs Deno and GitHub CLI (`gh`). Run `gh auth login` in Terminal, then approve the widget’s command permission for two fixed `gh` queries. They reuse your CLI session. Alerts for new review requests are off by default and need notification permission when enabled.

If either script widget reports missing Deno, install it and retry. If Inbox can’t find `gh`, install GitHub CLI. If it reports a sign-in problem, run `gh auth login` again and choose **Try Again**. Reconnect if you’re offline, or wait for the next refresh if GitHub is rate-limiting requests. If you see **Partial results**, refresh to retry the failed query. If you denied access, open **Settings → Privacy** to change that widget’s decision. See [Permissions and troubleshooting](/guides/permissions-and-troubleshooting/).
