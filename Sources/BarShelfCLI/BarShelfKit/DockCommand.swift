import Foundation
import MenubucketCore

/// `barshelf dock …` — the BarShelf Dock's profiles from Terminal (R15).
///
/// `list` reads `dock.json`; `use` asks the running app through its URL
/// scheme (the app owns the switch); `restore-apple-dock` works with the app
/// not running at all, which is the point of it.
public enum DockCommand {
    public static let usage = """
        usage:
          barshelf dock list                  List dock profiles (* = active).
          barshelf dock use <profile>         Switch profile by name, id, or number.
          barshelf dock next | previous       Switch to the next or previous profile.
          barshelf dock restore-apple-dock    Bring back the Apple Dock if BarShelf
                                         left it hidden.
        """

    public static var configurationURL: URL {
        HeadlessInstaller.defaultWidgetsDirectory
            .deletingLastPathComponent()
            .appendingPathComponent("dock.json")
    }

    public static func run(
        arguments: [String],
        configurationURL: URL = DockCommand.configurationURL,
        openURL: (URL) -> Bool = DockCommand.openInApp,
        appleDock: () -> AppleDock = { AppleDock() },
        appIsRunning: () -> Bool = DockCommand.appIsRunning,
        saveConfiguration: (DockConfiguration, URL) throws -> Void = { try $0.save(to: $1) }
    ) -> Int32 {
        guard let subcommand = arguments.first else {
            BarShelfMain.printError(usage)
            return 1
        }
        let rest = Array(arguments.dropFirst())
        switch subcommand {
        case "list", "ls":
            guard let config = readConfiguration(configurationURL) else { return 1 }
            print(list(config))
            return 0
        case "use", "switch":
            let query = rest.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !query.isEmpty else {
                BarShelfMain.printError("usage: barshelf dock use <profile>")
                return 1
            }
            guard let config = readConfiguration(configurationURL) else { return 1 }
            guard let profile = config.profile(matching: query) else {
                BarShelfMain.printError("barshelf: no dock profile matches \"\(query)\"")
                BarShelfMain.printError(list(config))
                return 1
            }
            return send(query: "profile=\(encode(profile.id))", openURL: openURL)
        case "next":
            return send(query: "next", openURL: openURL)
        case "previous", "prev":
            return send(query: "previous", openURL: openURL)
        case "restore-apple-dock":
            // A running BarShelf owns dock.json and would save its own copy
            // over an edit made here, hiding the Dock again at next launch.
            if appIsRunning() {
                let status = send(query: "restore-apple-dock", openURL: openURL)
                if status == 0 { print("asked BarShelf to bring back the Apple Dock") }
                return status
            }
            let dock = appleDock()
            // A damaged file costs the backup, not the Dock: it still shows.
            var config = readConfiguration(configurationURL)
                ?? DockConfiguration()
            do {
                if let backup = config.appleDockBackup {
                    try dock.restoreChecked(backup)
                    config.appleDockBackup = nil
                    // "Instead of the Apple Dock" would hide it again at launch.
                    if config.mode == .replace { config.mode = .alongside }
                    do {
                        try saveConfiguration(config, configurationURL)
                    } catch {
                        // The Dock is back; what failed is the note that keeps
                        // BarShelf from hiding it again at its next launch.
                        print("restored the Apple Dock's own settings")
                        BarShelfMain.printError("barshelf: but couldn't update \(configurationURL.path): \(error.localizedDescription)")
                        BarShelfMain.printError("  BarShelf may hide the Apple Dock again when it next starts; choose another Dock mode in BarShelf, or run this again.")
                        return 1
                    }
                    print("restored the Apple Dock's own settings")
                } else if dock.isHidden {
                    try dock.unhideWithoutBackupChecked()
                    print("the Apple Dock shows again")
                } else {
                    print("the Apple Dock is not hidden")
                }
                return 0
            } catch {
                BarShelfMain.printError("barshelf: couldn't restore the Apple Dock: \(error.localizedDescription)")
                return 1
            }
        default:
            BarShelfMain.printError("barshelf: unknown dock command \"\(subcommand)\"")
            BarShelfMain.printError(usage)
            return 1
        }
    }

    /// `dock.json` without touching it, or nil after saying why not. The app
    /// sets a damaged file aside and warns; doing it here would hide that.
    private static func readConfiguration(_ url: URL) -> DockConfiguration? {
        do {
            return try DockConfiguration.read(from: url)
        } catch {
            BarShelfMain.printError("barshelf: couldn't read \(url.path): \(error.localizedDescription)")
            BarShelfMain.printError("  The file was left as it is. Any Apple Dock settings saved in it can't be used until it is repaired.")
            return nil
        }
    }

    static func list(_ config: DockConfiguration) -> String {
        config.profiles.enumerated().map { index, profile in
            let marker = profile.id == config.activeProfileID ? "*" : " "
            var line = "\(marker) \(index + 1). \(profile.name)  [\(profile.id)]  \(profile.items.count) item(s)"
            if profile.appleDock != nil { line += ", Apple Dock layout" }
            return line
        }.joined(separator: "\n")
    }

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+"))) ?? value
    }

    private static func send(query: String, openURL: (URL) -> Bool) -> Int32 {
        guard let url = URL(string: "barshelf://dock?\(query)") else { return 1 }
        guard openURL(url) else {
            BarShelfMain.printError("barshelf: couldn't reach BarShelf (is it installed?)")
            return 1
        }
        return 0
    }

    /// How `pgrep` finds the app and only the app. The keyboard helper is
    /// the same executable with arguments (`barshelf-app automation-helper …`)
    /// and can outlive a crashed app; taking it for the app sent the restore
    /// request to nobody and left the Apple Dock hidden, in exactly the
    /// situation this command exists for. `$` ends the match at the name.
    static let appProcessArguments = ["-U", String(getuid()), "-f", "Contents/MacOS/barshelf-app$"]

    public static func appIsRunning() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = appProcessArguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// `open -g` hands the URL to BarShelf without bringing anything forward.
    public static func openInApp(_ url: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-g", url.absoluteString]
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}
