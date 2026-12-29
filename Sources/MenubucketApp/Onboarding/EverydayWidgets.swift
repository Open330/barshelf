import Foundation
import MenubucketCore

/// The widgets setup offers to put first in the popup: the next event, the
/// weather and new downloads. They say something the menu bar and the Dock
/// don't, but each one needs a permission, so none is added before the
/// person presses the button under the list of what it allows.
@MainActor
enum EverydayWidgets {
    struct Item: Identifiable {
        let widget: LoadedWidget
        let candidate: WidgetDiscovery.Candidate
        /// What the button allows for this widget; nil when adding it allows
        /// nothing and its card asks instead.
        let allows: InstallConsent.Shown?
        /// Its place on the starters' page, ahead of the starters.
        let order: Double
        var id: String { widget.id }
    }

    /// Why adding one did not work; gone once that widget loads.
    struct Problem: Equatable {
        let id: String
        let text: String
    }

    /// Bundled names in page order, with the size each gets there.
    static let names: [(name: String, size: String?)] = [("next-meeting", nil), ("weather", nil), ("downloads-new", "M")]

    /// The ones not installed yet, read from this copy of BarShelf.
    static func missing() -> [Item] {
        names.enumerated().compactMap { index, entry in
            guard let directory = WidgetInstallFlow.bundledWidgetDirectory(named: entry.name),
                  let candidate = try? WidgetInstallFlow.discoverBundledWidget(at: directory).candidates.first,
                  !WidgetInstallFlow.isInstalled(id: candidate.manifest.id)
            else { return nil }
            return Item(
                widget: LoadedWidget(manifest: candidate.manifest, directory: directory),
                candidate: candidate,
                allows: InstallConsent.shown(for: candidate, in: directory),
                order: Double(index - names.count)
            )
        }
    }

    /// Installs `items`, allowing exactly what each one listed, and puts
    /// them at the top of the starters' page. Returns what went wrong.
    static func add(_ items: [Item], to runtime: WidgetRuntime) -> [Problem] {
        var problems: [Problem] = []
        var added: [Item] = []
        for item in items where !WidgetInstallFlow.isInstalled(id: item.id) {
            do {
                try WidgetInstallFlow.install(candidate: item.candidate)
            } catch {
                problems.append(Problem(id: item.id, text: "\(item.widget.displayName): \(WidgetInstallFlow.userFacingDescription(of: error))"))
                continue
            }
            added.append(item)
            if item.allows != nil { runtime.allowInstalled(item.candidate.manifest) }
            if runtime.prefs.override(for: item.id)?.group == nil {
                let size = names.first { $0.name == item.widget.directory.lastPathComponent }?.size
                runtime.prefs.setOverride(group: WidgetRuntime.starterPage, order: item.order, size: size, for: item.id)
            }
        }
        runtime.loadWidgets()
        for item in added where !runtime.widgets.contains(where: { $0.id == item.id }) {
            problems.append(Problem(id: item.id, text: String(localized: "\(item.widget.displayName) is installed but didn't load. Reinstall it from its page in the Gallery.")))
        }
        return problems
    }
}
