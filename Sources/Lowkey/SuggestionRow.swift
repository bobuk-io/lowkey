import SwiftUI
import LowkeyCore
import BobukUI

/// Native actions around BobukKit's shared layout; search and deletion stay in Lowkey.
struct SuggestionRow: View {
    let suggestion: Suggestion
    let selected: Bool
    let badgeWidth: CGFloat
    let palette: PickerPalette
    let scale: CGFloat
    let onChoose: () -> Void
    let onRemove: () -> Void
    /// The keyboard focus came to the row, with Keyboard navigation on.
    let onFocus: () -> Void
    /// ↑ or ↓ in the focused row.
    let onMove: (Int) -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        PickerRow(selected: selected, focused: focused, palette: palette) {
            HStack(spacing: PickerMetrics.columnSpacing * scale) {
                Button(action: onChoose) {
                    HStack(spacing: PickerMetrics.columnSpacing * scale) {
                        PickerBadge(badge, width: badgeWidth, palette: palette, emphasized: !isHistory)
                        // A long title takes the whole line rather than squeezing the host to a few pixels.
                        ViewThatFits(in: .horizontal) {
                            if let detail {
                                HStack(spacing: PickerMetrics.columnSpacing * scale) {
                                    titleText.fixedSize()
                                    Text(detail).scaledFont(size: 10.5).lineLimit(1).truncationMode(.middle)
                                        .foregroundStyle(Color(nsColor: palette.secondary))
                                        .frame(idealWidth: 90 * scale, maxWidth: .infinity, alignment: .trailing)
                                }
                            }
                            titleText.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: PickerMetrics.rowHeight * scale)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused)
                .focusEffectDisabled() // PickerRow draws the outline
                .accessibilityLabel(Self.spokenName(suggestion))
                .accessibilityAddTraits(selected ? .isSelected : [])
                if isHistory {
                    // BobukKit's close glyph; it brightens on hover like other row actions.
                    GlyphButton(.close, label: "Remove \(title) from history", help: "Remove from history",
                                palette: palette, width: 18, height: 22, glyphSize: 11, hoverFill: false,
                                action: onRemove)
                    .opacity(selected || hovering ? 1 : 0)
                    .disabled(!(selected || hovering))
                    .accessibilityHidden(!(selected || hovering))
                } else {
                    Color.clear.frame(width: 18 * scale, height: 22 * scale).accessibilityHidden(true)
                }
            }
        }
        .onHover { hovering = $0 }
        .onChange(of: focused) { if focused { onFocus() } }
        .onKeyPress(keys: [.return, .upArrow, .downArrow]) { press in
            switch press.key {
            case .upArrow: onMove(-1)
            case .downArrow: onMove(1)
            default: onChoose() // Return keeps the promise of the footer; Space presses the button.
            }
            return .handled
        }
        .environment(\.panelTextScale, scale)
    }

    private var titleText: some View {
        Text(title).scaledFont(size: 13).lineLimit(1).truncationMode(.middle)
            .foregroundStyle(Color(nsColor: palette.text))
    }

    static func spokenName(_ suggestion: Suggestion) -> String {
        switch suggestion {
        case .site(let site): "Site \(site.alias.uppercased()), \(site.displayTitle)"
        case .history(let text): "History \(text)"
        }
    }

    private var isHistory: Bool { if case .history = suggestion { return true }; return false }
    private var badge: String { if case .site(let site) = suggestion { return site.alias.uppercased() }; return "↺" }
    private var title: String { if case .site(let site) = suggestion { return site.displayTitle }; return suggestion.text }
    private var detail: String? { if case .site(let site) = suggestion { return site.url?.host() ?? site.startURL }; return nil }
}
