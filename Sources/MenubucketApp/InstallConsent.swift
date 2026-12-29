import Foundation
import MenubucketCore

/// When the install window's answer also allows what the widget asks for.
///
/// Only for a widget that ships inside BarShelf and was not installed before:
/// the window lists everything that widget declares, so asking the same again
/// on its card adds a step and no information. A widget or plugin from
/// anywhere else, an update and a replaced copy still ask before they run.
enum InstallConsent {
    /// The permissions the window lists and the answer allows; nil when
    /// installing allows nothing and the card has to ask.
    static func lines(
        for manifest: Manifest, workflow: WorkflowDefinition?, isBundled: Bool, isInstalled: Bool
    ) -> [WidgetPermissionSummary.Line]? {
        guard isBundled, !isInstalled, PermissionStore.requiresApproval(for: manifest) else { return nil }
        let lines = WidgetPermissionSummary.lines(for: manifest, workflow: workflow)
        guard !lines.isEmpty, !lines.contains(where: { $0.tone == .blocked }) else { return nil }
        return lines
    }

    /// Bundled widgets can also be found in the checkout a build was made
    /// from; only the ones inside the running, signed app count here.
    static func isInsideApp(_ directory: URL, resources: URL? = Bundle.main.resourceURL) -> Bool {
        guard let resources else { return false }
        let root = resources.appendingPathComponent("widgets", isDirectory: true).resolvingSymlinksInPath().path
        return directory.resolvingSymlinksInPath().path.hasPrefix(root + "/")
    }

    /// What a pack's window showed for one bundled widget. The widget is read
    /// again when its turn comes, so the answer counts only for the same set.
    struct Shown {
        let permissions: Manifest.Permissions?
        let phrases: [String]

        func covers(_ manifest: Manifest) -> Bool { manifest.permissions == permissions }
    }

    static func shown(for entry: RegistryWidgetEntry) -> Shown? {
        guard let name = entry.install.bundled,
              let directory = WidgetInstallFlow.bundledWidgetDirectory(named: name),
              let discovery = try? WidgetInstallFlow.discoverBundledWidget(at: directory),
              let candidate = discovery.candidates.first(where: { $0.manifest.id == entry.id })
        else { return nil }
        return shown(for: candidate, in: directory)
    }

    static func shown(for candidate: WidgetDiscovery.Candidate, in directory: URL) -> Shown? {
        guard let lines = lines(
            for: candidate.manifest, workflow: InstallCandidate.loadWorkflow(for: candidate),
            isBundled: isInsideApp(directory), isInstalled: WidgetInstallFlow.isInstalled(id: candidate.manifest.id)
        ) else { return nil }
        return Shown(permissions: candidate.manifest.permissions, phrases: lines.map(\.text))
    }
}
