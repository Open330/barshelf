import AppKit
import Combine

/// Whether BarShelf's menu bar items can actually be seen.
///
/// macOS gives no notice when it has no room for a status item. On a full
/// menu bar it moves the item's window off every screen; on a MacBook with a
/// notch the item can also land in the gap the notch covers; macOS 27 puts it
/// behind a « button. Either way the
/// item is "there" to AppKit and gone for the person — and BarShelf has no
/// Dock icon, so a hidden main item leaves a new user with no way in. This
/// notices, so the BarShelf window can say so.
@MainActor
final class MenuBarVisibility: ObservableObject {
    static let shared = MenuBarVisibility()

    /// The main BarShelf item is hidden.
    @Published private(set) var mainHidden = false
    /// Widgets shown as their own menu bar item that are hidden.
    @Published private(set) var hiddenWidgetIDs: [String] = []

    /// What a screen offers status items: its frame, and on a Mac with a
    /// notch, the menu bar areas either side of it (`auxiliaryTopLeftArea`,
    /// `auxiliaryTopRightArea`).
    struct ScreenArea: Equatable {
        var frame: NSRect
        var leftOfNotch: NSRect?
        var rightOfNotch: NSRect?
    }

    /// An item is visible when its center is on a screen and, on a screen
    /// with a notch, it sits wholly in the menu bar either side of it.
    /// macOS 26 parks items it has no room for at the notch's edge, stacked
    /// on one another and mostly under it (seen: three at x 927–998 against
    /// a notch spanning 751–959), so any overlap with the notch counts.
    nonisolated static func isVisible(itemFrame: NSRect, screens: [ScreenArea]) -> Bool {
        guard itemFrame.width > 0 else { return false }
        let center = NSPoint(x: itemFrame.midX, y: itemFrame.midY)
        guard let screen = screens.first(where: { $0.frame.contains(center) }) else {
            // Above the top of a screen is where every item goes while the
            // menu bar is slid away (a full-screen app, auto-hide): nothing to
            // tell from there. An item macOS has no room for goes elsewhere.
            return screens.contains { center.x >= $0.frame.minX && center.x < $0.frame.maxX && itemFrame.minY >= $0.frame.maxY - 1 }
        }
        if let left = screen.leftOfNotch, let right = screen.rightOfNotch {
            let slack: CGFloat = 1
            return itemFrame.minX >= right.minX - slack || itemFrame.maxX <= left.maxX + slack
        }
        return true
    }

    /// macOS 27 puts items it has no room for behind a « button and leaves
    /// their window where it was, so the frame alone says "visible" (measured
    /// on 27.3). It does stop drawing the window, which `drawn` reports. A
    /// menu bar that is itself away (a full-screen app, auto-hide, the lock
    /// screen) stops the drawing too, so without one on the item's screen the
    /// answer is unknown: nil.
    nonisolated static func isHidden(itemFrame: NSRect, drawn: Bool, screens: [ScreenArea], menuBars: [NSRect]) -> Bool? {
        let center = NSPoint(x: itemFrame.midX, y: itemFrame.midY)
        // Off every screen: the first screen is the one with the main menu bar.
        guard let screen = screens.first(where: { $0.frame.contains(center) }) ?? screens.first,
              menuBars.contains(where: { isMenuBar($0, of: screen.frame) }) else { return nil }
        return !drawn || !isVisible(itemFrame: itemFrame, screens: screens)
    }

    /// Whether a window sits where a screen's menu bar does: along its whole
    /// top edge, and no taller than a menu bar beside a notch.
    nonisolated static func isMenuBar(_ window: NSRect, of screen: NSRect) -> Bool {
        abs(window.minX - screen.minX) <= 1 && abs(window.width - screen.width) <= 1
            && abs(window.maxY - screen.maxY) <= 1 && window.height <= 60
    }

    /// The menu bars on screen now, in AppKit coordinates; none while the
    /// screen is locked. Reads window positions only, which needs no
    /// permission.
    private static func shownMenuBars() -> [NSRect] {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard session?["CGSSessionScreenIsLocked"] as? Bool != true,
              let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let level = Int(CGWindowLevelForKey(.mainMenuWindow))
        return windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == level,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            return NSRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
    }

    static func currentScreens() -> [ScreenArea] {
        NSScreen.screens.map { screen in
            ScreenArea(frame: screen.frame,
                       leftOfNotch: screen.auxiliaryTopLeftArea.map { global($0, on: screen.frame) },
                       rightOfNotch: screen.auxiliaryTopRightArea.map { global($0, on: screen.frame) })
        }
    }

    /// The notch areas in global coordinates, whether AppKit reports them so
    /// or relative to their screen (a notched display that is not the main one).
    nonisolated static func global(_ area: NSRect, on screen: NSRect) -> NSRect {
        screen.contains(NSPoint(x: area.midX, y: area.midY))
            ? area : area.offsetBy(dx: screen.minX, dy: screen.minY)
    }

    /// Re-reads the items' positions. Unknown while the menu bar itself is
    /// hidden (a full-screen app, or "Automatically hide and show the menu
    /// bar"): every item is off screen then, by design, so nothing changes.
    func update(main: NSStatusItem, widgets: [String: NSStatusItem]) {
        guard NSMenu.menuBarVisible() else { return }
        let screens = Self.currentScreens()
        var occlusionTells = false
        if #available(macOS 27, *) { occlusionTells = true }
        let menuBars = occlusionTells ? Self.shownMenuBars() : []
        func hidden(_ item: NSStatusItem, before: Bool) -> Bool {
            guard item.isVisible, let window = item.button?.window else { return false }
            guard occlusionTells else { return !Self.isVisible(itemFrame: window.frame, screens: screens) }
            return Self.isHidden(itemFrame: window.frame, drawn: window.occlusionState.contains(.visible),
                                 screens: screens, menuBars: menuBars) ?? before
        }
        let main = hidden(main, before: mainHidden)
        let widgetIDs = widgets.filter { hidden($0.value, before: hiddenWidgetIDs.contains($0.key)) }.map(\.key).sorted()
        if main != mainHidden { mainHidden = main }
        if widgetIDs != hiddenWidgetIDs { hiddenWidgetIDs = widgetIDs }
    }
}

import SwiftUI

/// Says which BarShelf menu bar items macOS has no room for, and what to do.
/// Empty while everything is visible.
struct MenuBarHiddenBanner: View {
    @ObservedObject var visibility = MenuBarVisibility.shared
    /// Inset for a page that is not a form (the shelf board).
    var padded = false
    let widgetName: (String) -> String?

    /// macOS 26 added a switch per app in System Settings ▸ Menu Bar. On 27.3
    /// it is behind Menu Bar Controls…; other versions may list it under
    /// Allow in the Menu Bar (not checked).
    static var menuBarHasSwitches: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    static let menuBarSettingsURL = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!

    /// What to do about a hidden icon, with the switch mentioned where macOS
    /// has one.
    static func mainHiddenMessage(menuBarHasSwitches: Bool) -> String {
        let noRoom = String(localized: "The BarShelf icon is hidden: the menu bar is full, or the icon is behind the camera notch. Hold ⌘ and drag other icons out of the menu bar to make room, or quit apps that put icons there. Opening BarShelf from Finder or Spotlight always brings back this window.")
        guard menuBarHasSwitches else { return noRoom }
        return noRoom + " " + String(localized: "If there is room, check that BarShelf is on in System Settings ▸ Menu Bar.")
    }

    var body: some View {
        if visibility.mainHidden {
            StatusBanner(
                tone: .warning,
                message: Self.mainHiddenMessage(menuBarHasSwitches: Self.menuBarHasSwitches),
                symbol: "menubar.rectangle"
            ) {
                if Self.menuBarHasSwitches {
                    Button("Menu Bar Settings…") { NSWorkspace.shared.open(Self.menuBarSettingsURL) }
                }
            }
            .padding(padded ? [.horizontal, .top] : [], Spacing.m)
        }
        let names = visibility.hiddenWidgetIDs.compactMap(widgetName)
        if !names.isEmpty {
            StatusBanner(
                tone: .warning,
                message: String(localized: "No room in the menu bar for \(names.formatted(.list(type: .and))). Make room by holding ⌘ and dragging other icons out, or set their placement to “Next to the BarShelf icon” on the Menu Bar page."),
                symbol: "menubar.rectangle"
            ) { EmptyView() }
            .padding(padded ? [.horizontal, .top] : [], Spacing.m)
        }
    }
}
