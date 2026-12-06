## Before installing

**OTP Codes** shows time-based one-time passwords (TOTP) from your OTPeek vault with a countdown and a copy button. The installation source on this page is the pinned OTP widget **0.1.0**. Its manifest leaves the minimum BarShelf version unspecified. [Pinned manifest](https://github.com/Open330/barshelf/blob/30e609d8ca438677f15cbe21867b8d30e892a3f5/Tests/fixtures/otpeek.widget.json)

Open **Rust core & CLI** in the OTPeek setup guide and install the `otpeek` CLI. If you use the install script, set `OTPEEK_BIN_DIR="$HOME/.cargo/bin"` to install it where BarShelf can find it. Make sure the CLI's vault at its default location contains the TOTP accounts you want to see. [OTPeek CLI and vault setup](https://github.com/jiunbae/otpeek/blob/ef3bb736580478a8ca8309442b7fb2082c0f51c8/README.md#quick-start)

Create a generic password entry in macOS Keychain with service `dev.barshelf` and account `otpeek-vault-password`. Run this command in Terminal and enter the OTPeek vault's master password at the prompt. [BarShelf v0.7.45 Keychain implementation](https://github.com/Open330/barshelf/blob/v0.7.45/Sources/MenubucketApp/KeychainStore.swift)

```sh
security add-generic-password \
  -s dev.barshelf \
  -a otpeek-vault-password -w
```

Use the BarShelf button under **Install** on this page. The web installer and package download use the same pinned .mbw. The app’s own gallery follows the publisher’s main branch. When installing from the app gallery, review its own permission prompt. On first run, review the requested access in BarShelf. The widget uses `otpeek` to list accounts and read codes, and BarShelf supplies the vault password from Keychain to the CLI. The **Show service icons** setting is on by default. It can send a service domain inferred from an account’s issuer or name to `www.google.com` to fetch its icon. Switch off **Show service icons** in widget settings to keep showing codes without icon lookups. [Pinned widget manifest](https://github.com/Open330/barshelf/blob/30e609d8ca438677f15cbe21867b8d30e892a3f5/Tests/fixtures/otpeek.widget.json) · [v0.7.45 OTP adapter](https://github.com/Open330/barshelf/blob/v0.7.45/Sources/MenubucketCore/OtpeekAdapter.swift)

The package uses the published [BarShelf widget schema](/schema/widget-0.1.json). The publisher’s app-gallery manifest still points to its older schema hostname. Use this schema for either manifest.

## Install from the local manifest

Save the [same pinned manifest](https://raw.githubusercontent.com/Open330/barshelf/30e609d8ca438677f15cbe21867b8d30e892a3f5/Tests/fixtures/otpeek.widget.json) as `widget.json` in a new folder named `otpeek-widget`. From its parent folder, run `barshelf install ./otpeek-widget`. If you extracted the CLI into a separate folder, use the full path to that executable. Review the app’s permissions after installation. [CLI setup](/guides/cli/)

## If codes do not appear

- **CLI missing.** Run `command -v otpeek` in Terminal. BarShelf searches `OTPEEK_BIN`, `~/.cargo/bin/otpeek`, `/opt/homebrew/bin/otpeek`, `/usr/local/bin/otpeek`, then `PATH`. If only Terminal finds the CLI, make sure it is in a location BarShelf can find and select **Refresh** on the card.
- **Vault won't open.** Check the service and account names in Keychain Access. Update the existing entry if the vault password changed. If you denied widget access, review it in **BarShelf Settings → Privacy**, then refresh. [Permissions and troubleshooting](/guides/permissions-and-troubleshooting/)
- **No TOTP accounts.** Check that the CLI vault contains TOTP accounts. For **No matching accounts**, turn off **Favorites only**, clear **Folder name (optional)** in widget settings, then refresh. [v0.7.45 empty states and filters](https://github.com/Open330/barshelf/blob/v0.7.45/Sources/MenubucketCore/OtpeekAdapter.swift)
