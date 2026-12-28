## Set up a session

Focus Timer needs nothing else in BarShelf 0.7.55 or later; earlier versions need Deno. **Focus duration (minutes)** defaults to 25 and accepts 1–120 minutes. An active or paused session keeps its current duration. The new setting applies after **Reset** or on the next session.

Press **Start**, then check the countdown ring. You can close the popup while it runs. Use **Pause** and **Resume** to take a break. At zero the card shows **Complete** and increments today’s completed sessions. Add the widget to the menu bar to see the remaining time there.

## Permissions and recovery

- Approve the widget’s notification permission in BarShelf so it can run. macOS controls whether BarShelf can display a notification. With macOS notifications off, you can still check the card’s completed state.
- If the card reports that Deno is missing, update BarShelf to 0.7.55 or later. If you edited the widget’s script, install Deno and choose **Retry** on the card’s error message. If you use Homebrew, run `brew install deno`.
- If the card shows **Complete** without an alert, check **System Settings → Notifications → BarShelf**.
