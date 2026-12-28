import AppKit
import SwiftUI
import LowkeyCore
import BobukCore
import BobukUI

/// The ⌘L prompt: an alias or an address, with suggestions from saved sites and input history.
/// Its footer shows what Return does and which profile the page will use.
@MainActor final class AddressPanel: BobukPanel, NSTextFieldDelegate, PageThemeProviding {
    private unowned let app: AppController
    private weak var target: WebWindowController?
    private var newWindow = false
    private var inCurrentProfile = false
    private var suggestions: [Suggestion] = []
    /// nil until the user picks a row with the arrow keys or the mouse.
    private var selected: Int?

    private let background = PickerSurfaceView(palette: ThemeCenter.shared.tokens.pickerPalette())
    private let accent = NSView()
    private let infoRow = NSStackView()
    private let infoGlyph = GlyphView(glyph: .lock)
    private let infoLabel = NSTextField(labelWithString: "")
    private let arrow = NSTextField(labelWithString: "→")
    private let field = NSTextField()
    private let list = NSStackView()
    private var rows: [NSHostingView<SuggestionRow>] = []
    private let footer: NSHostingView<AddressFooter>
    /// A hosting view reports the height of one line; the wrapped hints need more.
    private lazy var footerHeight = footer.heightAnchor.constraint(equalToConstant: 0)
    private let infoSeparator = Separator()
    private let listSeparator = Separator()
    private let footerSeparator = Separator()
    /// Palette colors only: light or dark by the target's page, never its Tint color as panel.
    var pageTheme: PageTheme { target?.chrome.pageTheme ?? PageTheme() }
    private var themeTokens: ThemeTokens { ThemeCenter.shared.tokens(page: pageTheme) }

    /// At the standard text size.
    static let width: CGFloat = 560
    private static let sideInset: CGFloat = 16
    private let scale: CGFloat

    /// Whether the event that submits has ⌘. Tests replace it.
    var commandHeld: @MainActor () -> Bool = { NSApp.currentEvent?.modifierFlags.contains(.command) ?? false }
    /// Replaces the VoiceOver announcements of a visible prompt in tests.
    var onAnnounce: (@MainActor (String) -> Void)?
    /// The announcement that waits for its pause.
    private(set) var announcement: Task<Void, Never>?
    private var spokenResult = ""

    /// `textScale` is the panel text scale of BobukKit, 0.8–2.0.
    init(app: AppController, textScale: Double = ChatTextScale.standard) {
        self.app = app
        scale = CGFloat(ChatTextScale.clamped(textScale))
        footer = NSHostingView(rootView: AddressFooter(hints: [], palette: ThemeCenter.shared.tokens.pickerPalette(),
                                                       scale: scale, onSettings: {}))
        // A prompt: floating, activating, on the active Space; it closes on focus loss, on app
        // deactivation, with Esc and with ⌘W (all by ordering out).
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width * scale, height: 120 * scale), kind: .prompt)
        onCommandKey = { [weak self] _, command in
            guard let self else { return false }
            switch command {
            case .text(#selector(NSText.copy(_:))): return self.copyPageAddress()
            case .commandReturn: // The field editor has no command for ⌘Return.
                self.submit(text: self.input, commandHeld: true)
                return true
            default: return false
            }
        }
        build()
        // Both are posted on the main thread.
        NotificationCenter.default.addObserver(self, selector: #selector(themeDidChange),
                                               name: ThemeCenter.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(themeDidChange),
                                               name: LowkeyWindow.pageThemeDidChange, object: nil)
        app.addressPanel = self
    }

    @objc private func themeDidChange() { applyTheme() }

    /// A window or a site changed under the open prompt: never keep the old promise.
    func contextDidChange() { refresh() }

    private func insets(top: CGFloat, side: CGFloat, bottom: CGFloat) -> NSEdgeInsets {
        NSEdgeInsets(top: top * scale, left: side * scale, bottom: bottom * scale, right: side * scale)
    }

    private func build() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false

        infoGlyph.translatesAutoresizingMaskIntoConstraints = false
        infoGlyph.widthAnchor.constraint(equalToConstant: 10 * scale).isActive = true
        infoGlyph.heightAnchor.constraint(equalToConstant: 10 * scale).isActive = true
        infoLabel.font = .monospacedSystemFont(ofSize: 10.5 * scale, weight: .regular)
        infoLabel.lineBreakMode = .byTruncatingMiddle
        infoLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        infoRow.orientation = .horizontal
        infoRow.spacing = 7 * scale
        infoRow.edgeInsets = insets(top: 9, side: Self.sideInset, bottom: 9)
        infoRow.addArrangedSubview(infoGlyph)
        infoRow.addArrangedSubview(infoLabel)

        arrow.font = .systemFont(ofSize: 17 * scale)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 18 * scale)
        field.placeholderString = "Alias or address"
        field.delegate = self
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setAccessibilityLabel("Alias or address")
        let input = NSStackView(views: [arrow, field])
        input.orientation = .horizontal
        input.spacing = 10 * scale
        input.edgeInsets = insets(top: 12, side: Self.sideInset, bottom: 12)

        list.orientation = .vertical
        list.spacing = 0
        list.edgeInsets = insets(top: 4, side: 6, bottom: 4)

        footer.sizingOptions = []
        footerHeight.isActive = true
        let footerRow = NSStackView(views: [footer])
        footerRow.edgeInsets = insets(top: 8, side: Self.sideInset, bottom: 9)

        for view in [accent, infoRow, infoSeparator, input, listSeparator, list, footerSeparator, footerRow] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        accent.heightAnchor.constraint(equalToConstant: PickerMetrics.accentHeight).isActive = true

        background.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            background.widthAnchor.constraint(equalToConstant: Self.width * scale),
        ])
        contentView = background
    }

    // MARK: Showing

    func show(target: WebWindowController?, newWindow: Bool, prefill: String?, message: String?,
              inCurrentProfile: Bool = false) {
        configure(target: target, newWindow: newWindow, prefill: prefill, message: message,
                  inCurrentProfile: inCurrentProfile)
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    /// Populate and measure without activating the window; showing owns focus separately.
    func configure(target: WebWindowController?, newWindow: Bool, prefill: String?, message: String?,
                   inCurrentProfile: Bool = false) {
        self.target = target
        self.newWindow = newWindow
        self.inCurrentProfile = inCurrentProfile
        field.placeholderString = inCurrentProfile ? "Address in this profile" : "Alias or address"
        field.setAccessibilityLabel(inCurrentProfile ? "Address in this profile" : "Alias or address")
        field.stringValue = prefill ?? ""
        selected = nil
        spokenResult = ""
        setInfo(message: message)
        applyTheme()
        refresh()
        position()
    }

    /// The info row shows an error message, which keeps its own color on theme changes.
    private var infoShowsError = false

    private func setInfo(message: String?) {
        infoShowsError = message != nil
        if let message {
            infoGlyph.isHidden = true
            infoLabel.stringValue = message
            infoLabel.font = .systemFont(ofSize: 11.5 * scale)
            infoLabel.textColor = themeTokens.dangerNSColor
            infoRow.isHidden = false
        } else if let url = target?.webView.url, url.scheme != "about" {
            infoGlyph.isHidden = url.scheme != "https"
            infoLabel.stringValue = url.absoluteString
            infoLabel.font = .monospacedSystemFont(ofSize: 10.5 * scale, weight: .regular)
            infoLabel.textColor = NSColor(themeTokens.muted)
            infoRow.isHidden = false
        } else {
            infoRow.isHidden = true
        }
        infoSeparator.isHidden = infoRow.isHidden
    }

    /// 56 points below the top of the target window, else in the upper part of the main screen.
    private func position() {
        layoutIfNeededForSize()
        let size = frame.size
        if let parent = target?.window, parent.isVisible, !parent.isMiniaturized {
            setFrameOrigin(PanelPlacement.over(parent: parent.frame, size: size, inset: 56).origin)
        } else if let screen = NSScreen.main {
            let frame = PanelPlacement.frame(size: size, in: screen.visibleFrame,
                                             anchor: .upper(fraction: 0.28, minimum: 0), margin: 0)
            setFrameOrigin(frame.origin)
        }
    }

    /// Fits the window to its content, keeping the top edge in place.
    private func layoutIfNeededForSize() {
        fitHeight(to: background, width: Self.width * scale)
    }

    /// ⌘C with nothing selected copies the current page address.
    private func copyPageAddress() -> Bool {
        guard let editor = field.currentEditor(), editor.selectedRange.length == 0,
              let url = target?.webView.url, url.scheme != "about" else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        setInfo(message: nil)
        infoLabel.stringValue = "Copied: \(url.absoluteString)"
        return true
    }

    // MARK: Suggestions

    private func refresh() {
        suggestions = Suggestions.make(query: field.stringValue, sites: app.store.config.sites, history: app.store.history)
        if let index = selected, index >= suggestions.count { selected = suggestions.isEmpty ? nil : suggestions.count - 1 }
        let badgeWidth = PickerMetrics.badgeWidth(for: suggestions.compactMap {
            if case .site(let site) = $0 { return site.alias.uppercased() }
            return nil
        })
        let views = suggestions.enumerated().map { index, suggestion in
            SuggestionRow(suggestion: suggestion, selected: index == selected, badgeWidth: badgeWidth,
                          palette: themeTokens.pickerPalette(), scale: scale,
                          onChoose: { [weak self] in self?.submit(text: suggestion.text) },
                          onRemove: { [weak self] in self?.removeHistory(suggestion.text) },
                          onFocus: { [weak self] in self?.select(index) },
                          onMove: { [weak self] in
                              self?.focusField()
                              self?.moveSelection(by: $0)
                          })
        }
        // Rows stay in place, so a new selection does not take the keyboard focus from them.
        while rows.count > views.count { rows.removeLast().removeFromSuperview() }
        for (row, view) in zip(rows, views) { row.rootView = view }
        for view in views.dropFirst(rows.count) {
            let row = NSHostingView(rootView: view)
            row.translatesAutoresizingMaskIntoConstraints = false
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor, constant: -12 * scale).isActive = true
            row.heightAnchor.constraint(equalToConstant: PickerMetrics.rowHeight * scale).isActive = true
            rows.append(row)
        }
        // The order of Tab: the field, the rows, the footer.
        let order = [field] + rows + [footer]
        for (view, next) in zip(order, order.dropFirst() + [field]) { view.nextKeyView = next }
        list.isHidden = suggestions.isEmpty
        listSeparator.isHidden = suggestions.isEmpty
        refreshResult()
        if isVisible { layoutIfNeededForSize() }
    }

    private func removeHistory(_ text: String) {
        app.store.removeHistory(text)
        refresh()
        // A removed row takes the focus with it.
        if field.currentEditor() == nil { focusField() }
    }

    private func focusField() {
        guard isVisible else { return }
        makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    private func select(_ index: Int) {
        guard index != selected, suggestions.indices.contains(index) else { return }
        selected = index
        refresh()
    }

    private func moveSelection(by delta: Int) {
        selected = PickerSelection.move(selected, by: delta, count: suggestions.count, allowsEmpty: true)
        refresh()
    }

    // MARK: Result

    /// The text that Return submits now, for the footer and for the submission.
    private var input: String {
        AddressOutcome.input(typed: field.stringValue, selected: selected, suggestions: suggestions,
                             sites: app.store.config.sites)
    }

    private func outcome(commandHeld: Bool) -> AddressOutcome {
        app.addressOutcome(input, target: target, newWindow: newWindow || commandHeld, inCurrentProfile: inCurrentProfile)
    }

    private func refreshResult() {
        let results = AddressHint.hints(return: outcome(commandHeld: false), commandReturn: outcome(commandHeld: true),
                                        sites: app.store.config.sites)
        let hints = results.map {
            ShortcutHint($0.keys, $0.caption, role: $0.isProblem ? .warning : .normal, accessibilityDescription: $0.spoken)
        } + [.init("↑↓", "choose"), .init("⌘C", "copy URL"), .init("esc", "close")]
        footer.rootView = AddressFooter(hints: hints, palette: themeTokens.pickerPalette(), scale: scale, onSettings: { [weak self] in
            self?.orderOut(nil)
            self?.app.showSettings()
        })
        let width = (Self.width - 2 * Self.sideInset) * scale
        footerHeight.constant = ceil(NSHostingController(rootView: footer.rootView)
            .sizeThatFits(in: NSSize(width: width, height: .greatestFiniteMagnitude)).height)
        let result = results.map(\.spoken).joined(separator: ". ")
        // A selection also says its row: the focus stays in the field, so VoiceOver reads neither the row nor the footer.
        let row = selected.flatMap { suggestions.indices.contains($0) ? SuggestionRow.spokenName(suggestions[$0]) + ". " : nil }
        speak((row ?? "") + result)
    }

    /// After a short pause, so fast typing speaks only the last result. The first result waits for the name of the field.
    private func speak(_ text: String) {
        guard text != spokenResult else { return }
        let first = spokenResult.isEmpty
        spokenResult = text
        announcement?.cancel()
        announcement = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(first ? 900 : 350)) } catch { return }
            self?.announce(text, priority: first ? .medium : .high)
        }
    }

    private func announce(_ text: String, priority: NSAccessibilityPriorityLevel = .high) {
        if let onAnnounce { return onAnnounce(text) }
        guard isVisible else { return }
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: priority.rawValue])
    }

    func controlTextDidChange(_ obj: Notification) {
        selected = nil
        setInfo(message: nil)
        refresh()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
            return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            submit(text: input)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            orderOut(nil)
            return true
        default:
            return false
        }
    }

    private func submit(text: String, commandHeld: Bool? = nil) {
        let target = self.target
        if let error = app.submit(text, target: target, newWindow: newWindow || commandHeld ?? self.commandHeld(),
                                  inCurrentProfile: inCurrentProfile) {
            setInfo(message: error)
            layoutIfNeededForSize()
            refreshResult()
            announcement?.cancel()
            announce(error)
            if isVisible { NSSound.beep() }
            return
        }
        orderOut(nil)
    }

    // MARK: Theme

    private func applyTheme() {
        let tokens = themeTokens
        appearance = ThemeCenter.shared.chromeAppearance(page: pageTheme)
        background.palette = tokens.pickerPalette()
        arrow.textColor = NSColor(tokens.accent)
        field.textColor = NSColor(tokens.ink)
        if !infoShowsError { infoLabel.textColor = NSColor(tokens.muted) }
        for separator in [infoSeparator, listSeparator, footerSeparator] { separator.needsDisplay = true }
        infoGlyph.color = NSColor(tokens.muted)
        if isVisible { refresh() }
    }
}

/// BobukKit's footer at the text scale of the panel.
struct AddressFooter: View {
    let hints: [ShortcutHint]
    let palette: PickerPalette
    let scale: CGFloat
    let onSettings: () -> Void

    var body: some View {
        ShortcutFooter(hints, palette: palette, onSettings: onSettings)
            .environment(\.panelTextScale, scale)
    }
}

@MainActor private final class Separator: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 1) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(lowkeyTokens.stroke).setFill()
        bounds.fill()
    }
}
