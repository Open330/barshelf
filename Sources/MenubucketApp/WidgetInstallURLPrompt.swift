import AppKit
import MenubucketCore

/// Keeps invalid input in the dialog so it can be corrected before download.
@MainActor
final class WidgetInstallURLPrompt: NSObject, NSTextFieldDelegate {
    let alert = NSAlert()
    let field = NSTextField(frame: NSRect(x: 0, y: 56, width: 340, height: 24))
    let validationLabel = NSTextField(wrappingLabelWithString: "")

    override init() {
        super.init()
        alert.messageText = String(localized: "Install Widget from URL")
        alert.informativeText = String(localized: "Paste the address of a GitHub repository, an xbar or SwiftBar plugin on GitHub, or a .zip/.mbw file.")
        field.placeholderString = "https://github.com/user/widget-repo"
        field.setAccessibilityLabel(String(localized: "Widget URL"))
        field.delegate = self
        validationLabel.frame = NSRect(x: 0, y: 0, width: 340, height: 48)
        validationLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 80))
        accessory.addSubview(field)
        accessory.addSubview(validationLabel)
        alert.accessoryView = accessory
        alert.addButton(withTitle: String(localized: "Install")).keyEquivalent = "\r"
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        validate()
    }

    func run() -> String? {
        guard alert.runModal() == .alertFirstButtonReturn,
              Self.validationMessage(for: field.stringValue) == nil else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func controlTextDidChange(_ notification: Notification) {
        validate()
    }

    private func validate() {
        let message = Self.validationMessage(for: field.stringValue)
        alert.buttons[0].isEnabled = message == nil
        validationLabel.stringValue = message ?? String(localized: "Ready to review and install this widget.")
        let isEmpty = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        validationLabel.textColor = message != nil && !isEmpty ? .systemRed : .secondaryLabelColor
        field.setAccessibilityHelp(validationLabel.stringValue)
    }

    nonisolated static func validationMessage(for input: String) -> String? {
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(localized: "Enter a widget URL to continue.")
        }
        do {
            _ = try WidgetInstallSource.parse(input)
            return nil
        } catch {
            // Keep guidance short enough to read below the field; the input
            // itself stays editable instead of being repeated in an error.
            return String(localized: "Use an https:// address of a GitHub repository, a plugin script on GitHub, or a .zip/.mbw file.")
        }
    }
}
