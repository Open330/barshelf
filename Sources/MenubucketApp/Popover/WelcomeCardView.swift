import AppKit
import MenubucketCore
import SwiftUI
import UniformTypeIdentifiers

/// The welcome tip above the starters while setup is still under way: the
/// popup opened before the Welcome window was finished or closed (both of
/// which retire it, as does its close button). One line, so the first
/// readings stay in the opening view; the Welcome window says the rest.
struct WelcomeCardView: View {
    let addWidget: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: Spacing.stack) {
            Image(systemName: "sparkles")
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("Your first widgets.")
                .font(.callout)
                .lineLimit(1)
            Spacer(minLength: Spacing.xs)
            Button("Add Widget…", action: addWidget)
                .buttonStyle(.glass(.plain))
                .controlSize(.small)
            Button(action: dismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.icon)
            .hoverHint("Dismiss")
            .accessibilityLabel("Dismiss welcome tip")
        }
        .padding(.horizontal, Spacing.cardInset)
        .padding(.vertical, Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(Color.accentColor.opacity(Fill.Wash.soft))
        )
        .accessibilityElement(children: .contain)
    }
}

/// Where the welcome tip goes: it watches the welcome flag itself, so the tip
/// leaves an open popup the moment setup finishes, is skipped or closed —
/// not only when its own close button is pressed.
struct WelcomeTipSlot: View {
    @ObservedObject var prefs: WidgetPrefs
    /// The page and mode it belongs on (the first page, not while editing).
    let isShown: Bool
    let addWidget: () -> Void

    var body: some View {
        if isShown, prefs.welcomePending {
            WelcomeCardView(addWidget: addWidget) { prefs.dismissWelcome() }
        }
    }
}
