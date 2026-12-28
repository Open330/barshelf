import MenubucketCore
import SwiftUI

/// A `secret` setting: a password or token kept in the Keychain. The saved
/// value is never shown or put among the other settings; typing one replaces
/// it.
struct SecretSettingField: View {
    let title: String
    let widgetID: String
    let key: String
    let runtime: WidgetRuntime

    @State private var draft = ""
    @State private var isSaved = false
    @State private var failed = false
    @FocusState private var isFocused: Bool

    var body: some View {
        LabeledContent(title) {
            VStack(alignment: .leading, spacing: Spacing.hair) {
                HStack(spacing: Spacing.xs) {
                    SecureField(title, text: $draft, prompt: isSaved ? Text("Saved in Keychain") : nil)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .accessibilityLabel(title)
                        .focused($isFocused)
                        .onSubmit(save)
                    if !draft.isEmpty {
                        Button("Save", action: save)
                            .controlSize(.small)
                    } else if isSaved {
                        Button("Remove") { store("") }
                            .controlSize(.small)
                    }
                }
                if failed {
                    Text("Couldn’t save this in your Keychain. Unlock the Keychain, then try again.")
                        .font(.caption2)
                        .foregroundStyle(StatusTone.warning.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        // Like every other setting, it is kept without pressing anything.
        .onChange(of: isFocused) { _, focused in
            if !focused { save() }
        }
        .onDisappear(perform: save)
        .task {
            isSaved = runtime.hasSecretSetting(widgetID: widgetID, key: key)
        }
    }

    private func save() {
        // A copied token often brings its line break along.
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        store(value)
    }

    private func store(_ value: String) {
        do {
            try runtime.setSecretSetting(widgetID: widgetID, key: key, value: value)
            draft = ""
            failed = false
            isSaved = !value.isEmpty
        } catch {
            NSLog("barshelf: saving a secret setting of %@ failed: %@", widgetID, ErrorText.message(for: error))
            failed = true
        }
    }
}
