import SwiftUI

/// One line above the shelf when a widget on another page has a problem:
/// which one, what is wrong, and the way to its page. Without it the red dot
/// on the icon pointed at a card the popup was not showing.
struct WidgetProblemBanner: View {
    @ObservedObject var attention: ShelfAttention
    let currentPageIDs: Set<String>
    let onShow: (String) -> Void

    var body: some View {
        let elsewhere = Self.elsewhere(attention.problems, currentPageIDs: currentPageIDs)
        if let first = elsewhere.first {
            HStack(spacing: Spacing.xs) {
                Image(systemName: StatusTone.warning.symbol)
                    .chromeFont(.caption, weight: .semibold)
                    .foregroundStyle(StatusTone.warning.color)
                    .accessibilityHidden(true)
                // One line: the widget's name carries it, the detail gives
                // way first, and the full sentence is in the tooltip.
                HStack(spacing: Spacing.xxs) {
                    Text(first.name)
                        .fontWeight(.semibold)
                        .layoutPriority(1)
                    Text(first.message)
                        .foregroundStyle(.secondary)
                }
                .chromeFont(.callout)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(Self.message(first, others: elsewhere.count - 1))
                Spacer(minLength: Spacing.xxs)
                if elsewhere.count > 1 {
                    Pill(text: "+\(elsewhere.count - 1)")
                        .help(String(localized: "\(elsewhere.count - 1) more widgets need attention",
                                     comment: "Popup banner: count of other widgets with a problem"))
                }
                Button(String(localized: "Show", comment: "Popup banner: go to the widget with a problem")) {
                    onShow(first.widgetID)
                }
                .buttonStyle(.glass(.secondary))
                .controlSize(.small)
                    .chromeFont(.callout)
                .help(String(localized: "Go to \(first.name)"))
            }
            .padding(.leading, Spacing.s)
            .padding(.trailing, Spacing.xs)
            .padding(.vertical, Spacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(StatusTone.warning.color.opacity(Fill.Wash.soft))
            )
            .padding(.horizontal, Spacing.cardGap)
            .padding(.top, Spacing.cardGap)
            .accessibilityLabel(Self.message(first, others: elsewhere.count - 1))
            .accessibilityElement(children: .combine)
        }
    }

    /// Problems on pages other than the one shown: those on it have their
    /// own card in view.
    static func elsewhere(_ problems: [ShelfAttention.Problem], currentPageIDs: Set<String>) -> [ShelfAttention.Problem] {
        problems.filter { !currentPageIDs.contains($0.widgetID) }
    }

    static func message(_ problem: ShelfAttention.Problem, others: Int) -> String {
        others > 0
            ? String(localized: "\(problem.name): \(problem.message) (and \(others) more)", comment: "Popup banner")
            : String(localized: "\(problem.name): \(problem.message)", comment: "Popup banner")
    }
}
