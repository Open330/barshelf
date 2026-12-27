import AppKit
import MenubucketCore
import SwiftUI

/// Says that BarShelf runs from where it was downloaded, and puts it in
/// Applications: one button instead of quit, drag in Finder and open again.
struct MoveToApplicationsBanner: View {
    @State private var isMoving = false
    /// Why the button could not do it; the message then says how by hand.
    @State private var failure: String?

    var body: some View {
        StatusBanner(tone: .warning, message: failure ?? AppLocation.moveOffer) {
            if failure == nil {
                Button("Move to Applications") {
                    isMoving = true
                    Task {
                        failure = await AppMover.moveAndRelaunch()
                        isMoving = false
                    }
                }
                .disabled(isMoving)
            } else {
                Button("Quit BarShelf") { NSApp.terminate(nil) }
            }
        }
    }
}

@MainActor
enum AppMover {
    /// Copies this app to Applications, opens the copy and quits once that one
    /// has started (see `LaunchReceipt`). Quitting keeps an unfinished setup
    /// for it. Returns only when that did not work, with what to do instead.
    static func moveAndRelaunch() async -> String {
        let app = Bundle.main.bundleURL
        let team = CodeSignature.hostDeveloperIDTeam()
        do {
            let copy = try await Task.detached(priority: .userInitiated) {
                try AppRelocation.copy(app: app, to: URL(fileURLWithPath: "/Applications"), team: team)
            }.value
            // The new copy reads the settings files as it starts.
            UnsavedEdits.save()
            let previous = LaunchReceiptStore.read()
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            _ = try await NSWorkspace.shared.openApplication(at: copy, configuration: configuration)
            let receipt = await Task.detached { LaunchReceiptStore.waitForRelaunch(replacing: previous) }.value
            if receipt != nil { NSApp.terminate(nil) }
            return String(localized: "BarShelf is in your Applications folder now, but it did not open. Quit this one and open it from there.")
        } catch AppRelocation.Failure.alreadyThere {
            return String(localized: "Applications already has a BarShelf. Quit this one, then open that one or replace it in Finder.")
        } catch {
            NSLog("barshelf: move to Applications failed: %@", "\(error)")
            return AppLocation.moveAdvice
        }
    }
}
