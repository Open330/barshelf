# Find and use project files across two days

Use Recent Files to bring existing assets into a project and Downloads to find files in a folder with a modification time later than your last check. On day one, start a video edit with a title image. On day two, bring in the client's revised image and voice-over.

## Prepare your shelf

- Save `title-v1.png` to `~/Downloads`. Open your video editor with the project ready to import an image.
- Open BarShelf and check for Recent Files and Downloads. Add either missing widget from **⋯ → Add Widget…**. In both widgets, leave **Folder** set to `~/Downloads` for this example. [Recent Files details](/widgets/recent-files-grid/) [Downloads details](/widgets/downloads-new/)
- In BarShelf, allow the requested permissions to use the widgets. Both request folder read access to list files and read metadata such as modification times. For thumbnails, BarShelf can pass a permitted file path to macOS Quick Look, which can read file contents to generate the preview. Downloads also requests widget storage to remember the last check time.
- **Review Downloads before choosing Refresh.** Both the card's manual **Refresh** and **Mark as Seen** set the last check time to now, so the next reading can clear **New** badges for files you have yet to review. After the first successful reading, you can reopen the popup without moving that time. If a file is missing, check its location in Finder first.

## Work on day one and return the next day

### Day one · Import the first image

1. Find `title-v1.png` in Recent Files. Click its thumbnail to open it, then drag the thumbnail from the card into your editor. Check that the image appears in the project's media bin.
2. Look at Downloads. Its first successful folder reading sets the reference time, so files already there can appear among the five newest thumbnails without a **New** badge. If you've used Downloads before, review the files first, then choose **Mark as Seen** if it appears or **Refresh** to set the reference time for this example.

### Day two · Review and acknowledge the revisions

1. Download `title-v2.png` and `voiceover-v2.wav` to the same folder. Open the popup and check the new-file count and **New** badges. Suppose you last checked at 4 p.m. on day one and both revisions have modification times from day two. With no other qualifying files, Downloads counts two, even if you deleted an old test file from the folder. Deleted files are absent from the list the widget counts. A file downloaded today that still has a modification time at or before 4 p.m. on day one stays out of the new-file count.
2. Drag the revisions into your editor and verify that the updated image and audio appear in the project. Downloads shows up to five thumbnails, ordered by modification time, so the new-file count can be higher. Use Recent Files or Finder to find an asset outside those five.
3. After checking the assets, choose **Mark as Seen**. On the next reading, check that the reviewed files are no longer counted as new.

## Recover a missing file or folder

If a file is missing, locate it in Finder and check its folder and modification time. If the folder moved or access was denied, reselect **Folder** in the affected widget or review its permissions. If you refreshed Downloads too early, use Recent Files or Finder to recover the assets.
