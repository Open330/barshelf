import AppKit
import ApplicationServices

private let usage = """
Usage: barshelf-ax [--pid PID] dump
       barshelf-ax [--pid PID] press PATH EXPECTED_LABEL [ACTION]

Defaults to the running com.barshelf.app. Copy PATH and the expected
label, title or description from a fresh dump. ACTION defaults to AXPress.
"""

private func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
}

private func elements(_ value: CFTypeRef?) -> [AXUIElement] {
    guard let value else { return [] }
    if let array = value as? [AXUIElement] { return array }
    guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return [] }
    return [unsafeDowncast(value, to: AXUIElement.self)]
}

private func children(_ element: AXUIElement) -> [AXUIElement] {
    elements(attribute(element, kAXChildrenAttribute))
}

private func actionNames(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
    return names as? [String] ?? []
}

private func labels(_ element: AXUIElement) -> [(String, String)] {
    [("label", "AXLabel"), ("title", kAXTitleAttribute), ("description", kAXDescriptionAttribute)]
        .compactMap { field, name in
            guard let text = attribute(element, name) as? String, !text.isEmpty else { return nil }
            return (field, text)
        }
}

private func describe(_ element: AXUIElement) -> String {
    let role = attribute(element, kAXRoleAttribute) as? String ?? "unknown role"
    var fields = [role]
    fields += labels(element).map { "\($0.0)=\($0.1.debugDescription)" }
    if let value = attribute(element, kAXValueAttribute) as? String {
        fields.append("value=\(value.debugDescription)")
    } else if let value = attribute(element, kAXValueAttribute) as? NSNumber {
        fields.append("value=\(value)")
    }
    let actions = actionNames(element)
    if !actions.isEmpty { fields.append("actions=\(actions)") }
    return fields.joined(separator: " ")
}

private func dump(
    _ element: AXUIElement, path: String, level: Int = 0, ancestors: [AXUIElement] = []
) {
    let indent = String(repeating: "  ", count: level)
    guard !ancestors.contains(where: { CFEqual($0, element) }) else { return }
    print("\(indent)\(path)  \(describe(element))")
    guard level < 18 else {
        print("\(indent)  … depth limit")
        return
    }
    for (index, child) in children(element).enumerated() {
        dump(child, path: "\(path)/\(index)", level: level + 1, ancestors: ancestors + [element])
    }
}

private func rootElements(_ app: AXUIElement) -> [(String, AXUIElement)] {
    let extras = elements(attribute(app, kAXExtrasMenuBarAttribute))
    let windowCandidates = elements(attribute(app, kAXWindowsAttribute))
        + elements(attribute(app, kAXFocusedWindowAttribute))
        + children(app).filter {
            let role = attribute($0, kAXRoleAttribute) as? String
            return role == "AXWindow" || role == "AXPopover"
        }
    var windows: [AXUIElement] = []
    for candidate in windowCandidates where !windows.contains(where: { CFEqual($0, candidate) }) {
        windows.append(candidate)
    }
    return extras.enumerated().map { ("status/\($0.offset)", $0.element) }
        + windows.enumerated().map { ("window/\($0.offset)", $0.element) }
}

private func locate(_ path: String, in roots: [(String, AXUIElement)]) -> AXUIElement? {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count >= 2,
          let root = roots.first(where: { $0.0 == parts.prefix(2).joined(separator: "/") }) else { return nil }
    var element = root.1
    for part in parts.dropFirst(2) {
        let items = children(element)
        guard let index = Int(part), items.indices.contains(index) else { return nil }
        element = items[index]
    }
    return element
}

private func run() {
    var arguments = Array(CommandLine.arguments.dropFirst())
    if arguments == ["--help"] || arguments == ["-h"] {
        print(usage)
        return
    }
    var pid: pid_t?
    if arguments.first == "--pid" {
        guard arguments.count >= 2, let requested = pid_t(arguments[1]), requested > 0 else {
            fail(usage, code: 2)
        }
        pid = requested
        arguments.removeFirst(2)
    }
    let isDump = arguments == ["dump"]
    guard isDump || (arguments.first == "press" && (3...4).contains(arguments.count)) else {
        fail(usage, code: 2)
    }
    let applications = NSRunningApplication.runningApplications(withBundleIdentifier: "com.barshelf.app")
    guard let target = pid ?? (applications.count == 1 ? applications.first?.processIdentifier : nil) else {
        fail("Expected one running com.barshelf.app. Pass --pid for the signed RC if needed.")
    }
    guard NSRunningApplication(processIdentifier: target)?.bundleIdentifier?.hasPrefix("com.barshelf.") == true else {
        fail("PID \(target) must be a running app with a com.barshelf.* bundle identifier.")
    }
    guard AXIsProcessTrusted() else {
        fail("Accessibility access is required for this tool. Run it in the authorized test GUI session.")
    }
    let app = AXUIElementCreateApplication(target)
    AXUIElementSetMessagingTimeout(app, 2)
    let roots = rootElements(app)
    if isDump {
        guard !roots.isEmpty else { fail("No AX status item or windows found for PID \(target).") }
        if !roots.contains(where: { $0.0.hasPrefix("status/") }) {
            FileHandle.standardError.write(Data("No AX status item found for PID \(target).\n".utf8))
        }
        for (path, element) in roots {
            dump(element, path: path)
        }
        return
    }
    let path = arguments[1]
    let expected = arguments[2]
    let action = arguments.count == 4 ? arguments[3] : kAXPressAction
    guard let element = locate(path, in: roots) else { fail("AX path \(path) was not found. Dump it again.") }
    guard labels(element).contains(where: { $0.1 == expected }) else {
        fail("AX label no longer matches at \(path): \(describe(element)). Dump it again.")
    }
    guard actionNames(element).contains(action) else {
        fail("\(action) is not exported at \(path): \(describe(element))")
    }
    let result = AXUIElementPerformAction(element, action as CFString)
    guard result == .success else { fail("\(action) failed at \(path) (AX error \(result.rawValue)).") }
    print("Performed \(action) at \(path) (\(expected)).")
}

run()
