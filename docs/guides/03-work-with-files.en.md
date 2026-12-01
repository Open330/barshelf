# Find and use project files across two days

Use Recent Files to bring existing assets into a project and Downloads to see which files changed since your last check. On day one, start a video edit with a title image. On day two, bring in the client's revised image and voice-over.

## Prepare your shelf

- Save `title-v1.png` to `~/Downloads`. Open your video editor with the project ready to import an image.
- Open BarShelf and check for Recent Files and Downloads. Add either missing widget from **⋯ → Add Widget…**. In both widgets, leave **Folder** set to `~/Downloads` for this example and allow the requested folder access in BarShelf. [Recent Files details](/widgets/recent-files-grid/) [Downloads details](/widgets/downloads-new/)

## Work on day one and return the next day

### Day one · Import the first image

1. Find `title-v1.png` in Recent Files. Click its thumbnail to open it, then drag the thumbnail from the card into your editor. Check that the image appears in the project's media bin.
2. Look at Downloads. Its first successful reading sets the reference time, so files already there can appear among the five newest thumbnails without a **New** badge. If you've used Downloads before, review what's there and choose **Mark as Seen** or **Refresh** to set the reference time for this example.

### Day two · Review and acknowledge the revisions

1. Download `title-v2.png` and `voiceover-v2.wav` to the same folder. Open the popup and check for **New** badges. Downloads counts files whose modification time is later than the reference time. Reopening the popup keeps that time. The five thumbnails show the newest files by modification time, so the count can exceed the number of thumbnails.
2. Drag the revisions into your editor and verify that the updated image and audio appear in the project. Use Recent Files if an asset falls outside the five shown in Downloads.
3. After checking the assets, choose **Mark as Seen**. The card's manual **Refresh** also advances the reference time to the current check. On the next reading, check that the reviewed files have cleared from the new-file count.

## Recover a missing file or folder

If a file is missing, locate it in Finder and check its folder and modification time. If the folder moved or access was denied, reselect **Folder** in the affected widget or review its permissions. If you refreshed Downloads too early, use Recent Files or Finder to recover the assets.
