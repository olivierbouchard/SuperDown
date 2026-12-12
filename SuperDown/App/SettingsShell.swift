// SettingsShell.swift — the common settings window frame: a fixed sidebar on the left, the selected
// tab's pane on the right (GuideAppsSwift 04, « Fenêtre des réglages », sidebar format of 2026-11-09).
// Born in TaskMail; COPIED AS IS into SuperDown and other apps (like SettingRows.swift):
// no dependency on any app. Titles arrive already translated (the app's `tr`), nothing is translated here.
import AppKit
import SwiftUI

/// One tab of the settings: its translated title, an SF Symbol name (drawn in one color, like the
/// sidebars of Mail and the Finder) and its pane, given by the app in `SettingsShell`'s `content`.
protocol SettingsTab: Hashable, Identifiable {
    var title: String { get }
    var symbol: String { get }
}

/// A run of tabs in the sidebar, under a translated title (`nil`: no title, e.g. General alone on top).
struct SettingsTabGroup<Tab: SettingsTab>: Identifiable {
    let title: String?
    let tabs: [Tab]

    init(_ title: String? = nil, _ tabs: [Tab]) {
        self.title = title
        self.tabs = tabs
    }

    var id: [Tab.ID] { tabs.map(\.id) }
}

/// The settings window's content, 820 × 640 points whatever the language and the number of tabs:
/// sidebar 200 + pane 620 (the former window width, so the tab views keep their size). The pane is
/// the common rounded panel (corners 8, `.quinary`, outline, 16 points of margin). The sidebar never
/// folds and cannot be resized: a plain `List` in the sidebar style, not a `NavigationSplitView`
/// (which adds a button to hide the sidebar and a draggable divider).
///
/// The tab views must scroll by themselves (a `Form`, never `.scrollDisabled(true)`): the size is fixed.
struct SettingsShell<Tab: SettingsTab, Content: View>: View {
    static var sidebarWidth: CGFloat { 200 }
    static var paneWidth: CGFloat { 620 }
    static var height: CGFloat { 640 }
    /// The box every sidebar symbol is fitted in (see `rows`).
    static var iconSize: CGSize { CGSize(width: 20, height: 18) }

    @Binding var selection: Tab
    let groups: [SettingsTabGroup<Tab>]
    /// The pane's outline: black 20 % in light mode, `separatorColor` in dark mode (the guide's).
    var border: NSColor = SettingsShellColors.border
    @ViewBuilder let content: (Tab) -> Content

    var body: some View {
        HStack(spacing: 0) {
            List(selection: rowSelection) {
                ForEach(groups) { group in
                    if let title = group.title {
                        Section(title) { rows(group.tabs) }
                    } else {
                        Section { rows(group.tabs) }
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(width: Self.sidebarWidth)

            content(selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipShape(.rect(cornerRadius: 8))
                .background(.quinary, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: border)))
                .padding(16)
                .frame(width: Self.paneWidth)
        }
        .frame(width: Self.sidebarWidth + Self.paneWidth, height: Self.height)
    }

    private func rows(_ tabs: [Tab]) -> some View {
        ForEach(tabs) { tab in
            Label {
                Text(tab.title)
            } icon: {
                // A fixed icon column: most symbols are 15.5 to 19.5 pt wide in the sidebar, but some reach 24 to
                // 26 (`signature`, `eyeglasses`, measured 2026-11-09) and stuck out to the left. Each symbol is fitted
                // in the same 20 × 18 box, so the wide ones shrink and the column stays aligned.
                Image(systemName: tab.symbol)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Self.iconSize.width, height: Self.iconSize.height)
            }
            .tag(tab)
                // VoiceOver reads the row by its title (the symbol is decoration).
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tab.title)
        }
    }

    /// `List` wants an optional selection; a click in the empty part of the sidebar sends `nil`:
    /// ignored, a tab always stays shown.
    private var rowSelection: Binding<Tab?> {
        Binding(get: { selection }, set: { if let tab = $0 { selection = tab } })
    }
}

enum SettingsShellColors {
    /// Black 20 % in light mode, `separatorColor` in dark mode.
    static let border = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .separatorColor : NSColor(white: 0, alpha: 0.2)
    }
}
