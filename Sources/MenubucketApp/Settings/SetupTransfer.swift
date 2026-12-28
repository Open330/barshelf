import AppKit
import MenubucketCore
import SwiftUI
import UniformTypeIdentifiers

/// Settings ▸ Advanced: the whole setup to a file and back (`SetupArchive`).
struct SetupTransferSection: View {
    var body: some View {
        Section {
            LabeledContent {
                Button("Export Setup…", action: SetupTransfer.export)
            } label: {
                Text("Export setup")
                Text("Save your widgets, pages, menu bar, Dock profiles and keyboard script to one file, as a backup or for another Mac.")
            }
            LabeledContent {
                Button("Import Setup…", action: SetupTransfer.importSetup)
            } label: {
                Text("Import setup")
                Text("Replace this Mac’s setup with one from a file. The current one is kept as a backup.")
            }
        } header: {
            Text("Backup and Transfer")
                .settingsSectionTitle()
        } footer: {
            Text("The file leaves out the Keychain, permissions, and what widgets have saved, such as pinned clips. Anything typed into widget settings, the keyboard script or a widget’s own files is in it, tokens and passwords included.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

@MainActor
enum SetupTransfer {
    private static var fileType: UTType? { UTType(filenameExtension: SetupArchive.fileExtension) }

    // MARK: - Export

    static func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "BarShelf Setup.\(SetupArchive.fileExtension)"
        panel.allowedContentTypes = [fileType].compactMap { $0 }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // What is still being typed belongs in it.
        UnsavedEdits.save()
        do {
            let (archive, omitted) = try SetupArchive.capture(appVersion: AppVersionInfo.current.version ?? "0.0.0")
            try archive.write(to: url)
            let alert = NSAlert()
            alert.messageText = String(localized: "Setup exported")
            var text = [String(localized: "To use it on another Mac, open Settings ▸ Advanced in BarShelf there and choose Import Setup….")]
            if !omitted.linked.isEmpty {
                text.append(String(localized: "These widgets are links to folders elsewhere and are not in the file: \(omitted.linked.joined(separator: ", "))."))
            }
            if !omitted.partial.isEmpty {
                text.append(String(localized: "Hidden files, links and node_modules in these widgets are not in the file: \(omitted.partial.joined(separator: ", "))."))
            }
            alert.informativeText = text.joined(separator: "\n\n")
            alert.addButton(withTitle: String(localized: "OK"))
            alert.addButton(withTitle: String(localized: "Show in Finder"))
            if alert.runModal() == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } catch {
            present(String(localized: "The setup wasn’t exported"), reason(for: error))
        }
    }

    // MARK: - Import

    static func importSetup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [fileType].compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let archive: SetupArchive
        do { archive = try SetupArchive.read(from: url) } catch {
            present(String(localized: "This setup can’t be imported"), reason(for: error))
            return
        }

        let alert = NSAlert()
        alert.messageText = String(localized: "Replace this Mac’s BarShelf setup?")
        alert.informativeText = confirmation(for: archive)
        alert.addButton(withTitle: String(localized: "Import and Relaunch"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // Saved first, so the backup has it.
        UnsavedEdits.save()
        do { try archive.stage() } catch {
            present(String(localized: "This setup can’t be imported"), reason(for: error))
            return
        }
        relaunch()
    }

    static func confirmation(for archive: SetupArchive) -> String {
        let date = archive.exportedAt.formatted(date: .abbreviated, time: .shortened)
        var text = [String(localized: "The file is from \(date). Widgets in it: \(archive.widgetCount). BarShelf reopens with it and keeps your current setup as a backup.")]
        text.append(String(localized: "New and changed widgets ask for permission again. Open at login, the keyboard extension and hiding the Apple Dock aren’t turned on by the file. Import only a setup you made or trust."))
        let outside = SetupArchive.outsideWidgets()
        if !outside.isEmpty {
            text.append(String(localized: "These widgets are links to folders elsewhere and leave the shelf: \(outside.joined(separator: ", ")). The folders stay."))
        }
        return text.joined(separator: "\n\n")
    }

    /// The new copy waits for this one to quit before it reads the file.
    private static func relaunch() {
        let started = Date()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                if let error {
                    SetupArchive.discardPending()
                    present(String(localized: "BarShelf couldn’t reopen, so nothing was imported"), reason(for: error))
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
        // The new copy is already waiting; should its start be reported only
        // after that, neither may wait for the other.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                .contains(where: { $0.processIdentifier != getpid() && ($0.launchDate ?? .distantPast) >= started }) {
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: - The next launch

    /// Before any store reads its file.
    static func applyAtLaunch() -> SetupArchive.Outcome? {
        SetupArchive.applyPending(appVersion: AppVersionInfo.current.version ?? "0.0.0")
    }

    static func presentAfterLaunch(_ outcome: SetupArchive.Outcome) {
        switch outcome {
        case .applied(let backup):
            let alert = NSAlert()
            alert.messageText = String(localized: "Setup imported")
            alert.informativeText = SetupArchive.archive(inBackup: backup) != nil
                ? String(localized: "Widgets that need permission show it on their card. To go back, import the file in the backup folder.")
                : String(localized: "Widgets that need permission show it on their card. Your previous setup couldn’t be made into a file to import, but its files are in the backup folder.")
            alert.addButton(withTitle: String(localized: "OK"))
            alert.addButton(withTitle: String(localized: "Show Backup"))
            NSApp.activate()
            if alert.runModal() == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([backup])
            }
        case .unfinished(let backups):
            let alert = NSAlert()
            alert.messageText = String(localized: "The setup wasn’t imported")
            alert.informativeText = String(localized: "The import stopped part way, and BarShelf couldn’t put your previous setup back yet. Your files are in the backup folder.")
            alert.addButton(withTitle: String(localized: "OK"))
            alert.addButton(withTitle: String(localized: "Show Backup"))
            NSApp.activate()
            if alert.runModal() == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([backups])
            }
        case .failed(let failure, let detail):
            present(String(localized: "The setup wasn’t imported"),
                    (failure.map { reason(for: $0) } ?? detail) + "\n\n"
                        + String(localized: "Your setup is as it was."))
        }
    }

    // MARK: - Messages

    static func reason(for error: Error) -> String {
        switch error as? SetupArchive.Failure {
        case .notASetup: return String(localized: "The file isn’t a BarShelf setup.")
        case .newerFormat: return String(localized: "The file is from a newer version of BarShelf. Update BarShelf on this Mac, then try again.")
        case .tooLarge: return String(localized: "The widgets are larger than 64 MB together.")
        case .damaged(let detail): return String(localized: "Part of the setup can’t be read: \(detail)")
        case .stillRunning: return String(localized: "The other copy of BarShelf didn’t quit in time. Try again.")
        case .interrupted: return String(localized: "BarShelf stopped before the import was done. Some widgets may ask for permission again.")
        case nil: return ErrorText.message(for: error)
        }
    }

    private static func present(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "OK"))
        NSApp.activate()
        alert.runModal()
    }
}
