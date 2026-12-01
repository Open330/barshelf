## Prepare the Bitwarden CLI

The BarShelf v0.7.45 catalog bundles Bitwarden widget **0.5.2**, which requires **BarShelf 0.7.30 or later**. Install the Bitwarden CLI, for example with `brew install bitwarden-cli`. In Terminal, check that `bw --version` responds, then run `bw login` once and follow the CLI prompts. [Bitwarden CLI guide](https://bitwarden.com/help/cli/) · [v0.7.45 widget manifest](https://github.com/Open330/barshelf/blob/v0.7.45/widgets/bitwarden/widget.json)

## Install and sign in from BarShelf

1. Open **Install** on this page. For manual installation, download the [v0.7.45 Bitwarden package](https://raw.githubusercontent.com/Open330/barshelf/main/registry/packages/v0.7.45/bitwarden.mbw) and run `barshelf install ./bitwarden.mbw` from the download directory. [BarShelf CLI guide](/guides/cli/)
2. Review and approve the widget's request in BarShelf. The package declares `/bin/sh` to check the CLI, Bitwarden vault access to unlock and use items, and notifications for overdue sync. macOS notification settings separately control whether BarShelf can deliver those alerts. [Permissions and troubleshooting](/guides/permissions-and-troubleshooting/)
3. Select **Sign In** on the card. In BarShelf's sign-in dialog, check the server and email, which may be filled in from Terminal. Leave the server blank for bitwarden.com. Enter your master password in the dialog and select **Sign In**.
4. If **Two-Step Login** appears, select your method and enter the code in the dialog. To request a code for email two-step login, choose **Email** and continue with the code field empty. If Bitwarden is verifying a new device by email for an account without two-step login, choose **Use API Key…** and follow the dialog's instructions for entering your personal API key from the Bitwarden web vault. [v0.7.45 widget README](https://github.com/Open330/barshelf/blob/v0.7.45/widgets/bitwarden/README.md)

## Reopen a locked vault

Choose **Unlock** and enter your master password in BarShelf. If you enabled the eight-hour Touch ID option and the card offers **Unlock with Touch ID**, use it or choose **Use Password**. The vault locks after 10 minutes without a vault action, after at most one hour, and when the screen locks or the Mac sleeps. A successful unlock syncs BarShelf's copy of the vault.

- If the CLI is missing or unresponsive, check `command -v bw` and `bw status` in Terminal, then refresh the card. If you denied access, review the widget in **BarShelf Settings → Privacy**.
- If the card shows **Sign In**, sign in again. To change accounts or servers, lock the vault, select **Sign Out…** and confirm, then sign in with the intended account. BarShelf uses its own CLI profile, so the Terminal sign-in stays active. [v0.7.45 widget README](https://github.com/Open330/barshelf/blob/v0.7.45/widgets/bitwarden/README.md)
