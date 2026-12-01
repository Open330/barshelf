# Install the BarShelf CLI and package a widget

Set up the standalone v0.7.45 CLI, scaffold a workflow, and validate the .mbw package you create.

## Install the standalone CLI

On an Apple Silicon Mac with macOS 14 or later, download [barshelf-cli-0.7.45-arm64.tar.gz](https://github.com/Open330/barshelf/releases/download/v0.7.45/barshelf-cli-0.7.45-arm64.tar.gz). Save it in `~/Downloads`, or adjust the archive path below. Extract it into a fresh temporary directory and run `./barshelf` from there.

```sh
practice_dir="$(mktemp -d)"
cd "$practice_dir"
archive=barshelf-cli-0.7.45-arm64.tar.gz
tar -xzf "$HOME/Downloads/$archive"
./barshelf --version
```

## Create and package a workflow

After you see `barshelf 0.7.45`, run these commands in the same directory.

```sh
./barshelf new hello-shelf --kind workflow
./barshelf validate ./hello-shelf
./barshelf pack ./hello-shelf -o hello-shelf.mbw
./barshelf validate ./hello-shelf.mbw
```

- `new` creates `hello-shelf/widget.json` and `hello-shelf/workflow.json` and prints a line starting with `validate: OK`.
- Both checks print a success line beginning with `valid: 1 widget(s)`.
- `pack` prints `packed 3 file(s) →` followed by the path to `hello-shelf.mbw`. The archive contains the two JSON files and `manifest.sha256`.

The scaffold lists files in `~/Downloads` and declares read access to that folder in `widget.json`. The layout lives in `workflow.json`. If validation reports an error, fix the indicated file, validate the folder again, then repack and revalidate. Keep the `.mbw` output beside the widget folder.

To use `barshelf` from another folder in this Terminal session, run `export PATH="$practice_dir:$PATH"`.

## Optionally install and test

For this check, use the [BarShelf v0.7.45 app ZIP](https://github.com/Open330/barshelf/releases/download/v0.7.45/BarShelf-0.7.45-arm64.zip). Run `./barshelf install ./hello-shelf.mbw` from the same directory. In an interactive Terminal, review the permission summary before confirming. With non-interactive input, the CLI prints the summary and proceeds. BarShelf asks for widget access separately after installation. A fresh install reports `done: 1 installed, 0 failed`. Find **Hello Shelf** in the BarShelf popup and allow its declared folder access when prompted. Refresh the card to check that it shows recent Downloads files or the empty state. This last check confirms what the installed widget actually displays.

[Recover a denied BarShelf permission](/guides/permissions-and-troubleshooting/#restore-access-en).

[Return to the Widget Builder’s public JSON exercise](/guides/build-a-widget/).
