## Prepare the Bitwarden CLI

The BarShelf v0.7.45 catalog bundles Bitwarden widget **0.5.2**, which requires **BarShelf 0.7.30 or later**. Install the Bitwarden CLI, for example with `brew install bitwarden-cli`. Use `bw --version` in Terminal to verify the CLI. Sign in from the widget card. An existing Terminal login can fill in the server and email as suggestions. [Bitwarden CLI guide](https://bitwarden.com/help/cli/)

The package’s archived README includes earlier requirements. The linked manifest gives the host minimum for widget 0.5.2. Use card sign-in as described below.

## Install and sign in from BarShelf

1. Open **Install** on this page. For manual installation, download the [v0.7.45 Bitwarden package](https://raw.githubusercontent.com/Open330/barshelf/8b32913a9c179751e4864ed5699bd82548b8ca01/registry/packages/v0.7.45/bitwarden.mbw) and run `barshelf install ./bitwarden.mbw` from the download directory. [BarShelf CLI guide](/guides/cli/)
2. Review and approve the widget's request in BarShelf. The package declares `/bin/sh` to check the CLI, Bitwarden vault access to unlock and use items, and notifications for overdue sync. macOS notification settings separately control whether BarShelf can deliver those alerts. [Permissions and troubleshooting](/guides/permissions-and-troubleshooting/)
3. Select **Sign In** on the card. In BarShelf's sign-in dialog, check the server and email, which may be filled in from Terminal. Leave the server blank for bitwarden.com. Enter your master password in the dialog and select **Sign In**.
4. If **Two-Step Login** appears, select your method and enter the code in the dialog. To request a code for email two-step login, choose **Email** and continue with the code field empty. If Bitwarden is verifying a new device by email for an account without two-step login, choose **Use API Key…** and follow the dialog's instructions for entering your personal API key from the Bitwarden web vault.

## Reopen a locked vault

Choose **Unlock** and enter your master password in BarShelf. If you enabled the eight-hour Touch ID option and the card offers **Unlock with Touch ID**, use it or choose **Use Password**. The vault locks after 10 minutes without a vault action, after at most one hour, and when the screen locks or the Mac sleeps. A successful unlock syncs BarShelf's copy of the vault.

With Touch ID reopening enabled, an idle lock, screen lock or sleep seals BarShelf’s session in memory. BarShelf’s separate Bitwarden CLI profile may stay unlocked for up to eight hours from the last password entry. Choose **Lock** on the card to lock that profile immediately. Quitting BarShelf, changing enrolled fingerprints or reaching the eight-hour limit also locks it.

- If the CLI is missing or unresponsive, check `command -v bw` and `bw status` in Terminal, then refresh the card. If you denied access, review the widget in **BarShelf Settings → Privacy**.
- If the card shows **Sign In**, sign in again. To change accounts or servers, lock the vault, select **Sign Out…** and confirm, then sign in with the intended account. BarShelf uses its own CLI profile, so the Terminal sign-in stays active.

## When sync is overdue

The card warns after seven days without a successful sync by default. Use **Warn after days without sync** in widget settings to choose 1–90 days. Change **Notify when sync is overdue** to control the alert, which is on by default. Unlocking syncs BarShelf’s vault copy.
