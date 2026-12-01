# Study in a 25-minute focus session

Use Today and Focus Timer in the BarShelf popup to finish one concrete study task. For this session, solve three practice problems on derivatives and write down the step you want to review before class.

## Prepare your session

1. Open BarShelf from the menu bar and use Today to check the date and day of the week against your class schedule. Open your problem set and start with questions 4–6. [Today details](/widgets/today/)
2. If Focus Timer is missing, open **⋯ → Add Widget…** and add it from the gallery. In its widget settings, check that **Focus duration (minutes)** is `25`, the default. Focus Timer requires Deno. [Focus Timer details](/widgets/focus-timer/)
3. If BarShelf shows a permission card for Focus Timer, choose **Allow**. When macOS asks whether BarShelf can send notifications, allow them if you want an alert at the end.

## Run the 25 minutes

1. Press **Start**. Check that the countdown ring shows time remaining, then close the popup and work through the three problems. The timer keeps its state when you close the popup.
2. If you need to step away, reopen BarShelf and press **Pause**. Check that the time remaining holds steady. When you return, press **Resume** to continue from that time.
3. Use **Reset** to discard the current countdown and start a fresh session. If you edit the duration during a running or paused session, the new value applies after **Reset** or when you start again after completion.

## Check your result and recover

- At zero, reopen BarShelf and look for **Complete** and an increase in today's completed-session count. Check your three answers and write one note for class, such as “Review the chain rule in question 6.”
- If the card reports that Deno is missing and you use Homebrew, run this in Terminal. Then return to the card and choose **Refresh**.

```sh
brew install deno
```

- If the card shows **Complete** but you received no alert, check **System Settings → Notifications → BarShelf**. You can use the card's completion status and count even with macOS notifications turned off.
