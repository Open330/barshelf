import AppKit
import MenubucketCore
import SwiftUI

/// Says that BarShelf runs from where it was downloaded, and puts it in
/// Applications: one button instead of quit, drag in Finder and open again.
struct MoveToApplicationsBanner: View {
    @ObservedObject private var mover = AppMover.shared

    var body: some View {
        StatusBanner(tone: .warning, message: mover.failure ?? AppLocation.moveOffer) {
            if mover.failure == nil {
                Button { mover.start() } label: {
                    if mover.isMoving {
                        Text("Moving…", comment: "Button while BarShelf copies itself to Applications")
                    } else {
                        Text("Move to Applications")
                    }
                }
                .disabled(mover.isMoving)
            } else {
                Button("Quit BarShelf") { NSApp.terminate(nil) }
            }
        }
    }
}

/// One for the whole app: the welcome window and General settings both offer
/// the move, and what became of it outlasts either view.
@MainActor
final class AppMover: ObservableObject {
    static let shared = AppMover()

    /// While this is true the welcome window and the BarShelf window take no
    /// input: a change made after the new copy has read the settings would be
    /// lost when that one saves.
    @Published private(set) var isMoving = false
    /// Why the button could not do it, and what to do instead.
    @Published private(set) var failure: String?

    func start() {
        guard !isMoving, failure == nil else { return }
        isMoving = true
        Task {
            failure = await Self.moveAndRelaunch()
            isMoving = false
        }
    }

    /// Copies this app to Applications, opens the copy and quits once that one
    /// has started (see `LaunchReceipt`). Quitting keeps an unfinished setup
    /// for it. Returns only when that did not work, with what to do instead.
    private static func moveAndRelaunch() async -> String {
        let app = Bundle.main.bundleURL
        let team = CodeSignature.hostDeveloperIDTeam()
        let copy: URL
        do {
            copy = try await Task.detached(priority: .userInitiated) {
                try AppRelocation.copy(app: app, to: URL(fileURLWithPath: "/Applications"), team: team)
            }.value
        } catch AppRelocation.Failure.alreadyThere {
            return String(localized: "Applications already has a BarShelf. Quit this one, then open that one or replace it in Finder.")
        } catch {
            NSLog("barshelf: move to Applications failed: %@", "\(error)")
            return AppLocation.moveAdvice
        }
        // The new copy reads the settings files as it starts.
        UnsavedEdits.save()
        let previous = LaunchReceiptStore.read()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        do {
            let opened = try await NSWorkspace.shared.openApplication(at: copy, configuration: configuration)
            let receipt = await Task.detached { LaunchReceiptStore.waitForRelaunch(replacing: previous) }.value
            if receipt != nil {
                await handOver(to: opened)
                NSApp.terminate(nil)
            }
        } catch {
            NSLog("barshelf: the copy in Applications did not open: %@", "\(error)")
        }
        return String(localized: "BarShelf is in your Applications folder now, but it did not open. Quit this one and open it from there.")
    }

    /// Puts the new copy in front before this one quits. macOS brings the
    /// Finder forward when the active app quits, and the setup window that the
    /// new copy opened would end up behind the Downloads folder.
    private static func handOver(to opened: NSRunningApplication) async {
        guard NSApp.isActive else { return }
        NSApp.yieldActivation(to: opened)
        opened.activate(from: .current)
        for _ in 0..<20 where !opened.isActive {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if !opened.isActive { NSLog("barshelf: the copy in Applications did not come to the front") }
    }
}
