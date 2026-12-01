# Build a BarShelf widget

Make a local text card in the Widget Builder, then try a separate Terminal exercise that creates and packages a workflow widget. The Builder exercise uses the BarShelf app. You can complete the CLI exercise through archive validation with the standalone CLI alone.

## Make a text card in the Widget Builder

1. In the BarShelf popup, choose **Add Widget…**, then **Create Widget…** in the gallery.
2. Under **Data Source**, select **Static text** and type `Review the release checklist` in the **Text** field. Click **Continue**.
3. On **Display**, check that your sentence appears in the **Live preview**, then click **Continue** again.
4. Under **Name & placement**, enter `Release Note` as the widget name and choose a **Page**. Click **Create**, then **Show in Popup** to find the card on your shelf.

Static text stays local. This example needs no network, command, or folder access. Choose **Show in Finder** after creation to see the generated `widget.json` and `workflow.json`. If the name collides with an existing widget ID, change the name and try again.

## Create and package a workflow with the CLI

Get the separate `barshelf-cli-0.7.45-arm64.tar.gz` from the [v0.7.45 release](https://github.com/Open330/barshelf/releases/tag/v0.7.45). Extract it and make `barshelf` available on your `PATH`. In a new empty working directory, run these commands in order.

```sh
barshelf new hello-shelf --kind workflow
barshelf validate ./hello-shelf
barshelf pack ./hello-shelf -o hello-shelf.mbw
barshelf validate ./hello-shelf.mbw
```

The scaffold lists files in `~/Downloads` and declares read access to that folder in `widget.json`. The layout lives in `workflow.json`. If validation reports an error, fix the indicated file, validate the folder again, then repack and revalidate. Keep the `.mbw` output beside the widget folder.

### Optionally install and test

With BarShelf available, run `barshelf install ./hello-shelf.mbw` in Terminal. Review the permission summary before confirming. Find **Hello Shelf** in the BarShelf popup and allow its declared folder access when prompted. Refresh the card to check that it shows recent Downloads files or the empty state. This last check confirms what the installed widget actually displays.
