## Set up a session

Focus Timer needs Deno. **Focus duration (minutes)** defaults to 25 and accepts 1–120 minutes. An active or paused session keeps its current duration. The new setting applies after **Reset** or on the next session.

Press **Start**, then check the countdown ring. You can close the popup while it runs. Use **Pause** and **Resume** to take a break. At zero the card shows **Complete** and increments today’s completed sessions. Add the widget to the menu bar to see the remaining time there.

## Permissions and recovery

- Approve the widget’s notification permission in BarShelf so it can run. macOS controls whether BarShelf can display a notification. With macOS notifications off, you can still check the card’s completed state.
- If the card reports that Deno is missing, install Deno and choose **Retry** on the card’s error message. If you use Homebrew, run `brew install deno`.
- If the card shows **Complete** without an alert, check **System Settings → Notifications → BarShelf**.
