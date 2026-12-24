import Foundation

extension Notification.Name {
    /// Text fields that save on Return or when left: save what is typed now.
    static let commitTypedText = Notification.Name("BarShelf.commitTypedText")
    /// Settings that save a moment after the last change: save them now.
    static let saveChangedSettings = Notification.Name("BarShelf.saveChangedSettings")
}

/// Quitting ends the process without closing its views, so nothing leaves a
/// text field and no delayed save runs. This asks for both first.
@MainActor
enum UnsavedEdits {
    /// Two steps: a field hands its text to the settings pane it is in, which
    /// then saves it with everything else.
    static func save() {
        NotificationCenter.default.post(name: .commitTypedText, object: nil)
        NotificationCenter.default.post(name: .saveChangedSettings, object: nil)
    }
}
