import SwiftUI

#if os(macOS)
import AppKit

/// Non-focus-stealing Liquid Glass dropdown panel anchored below the toolbar search field.
@MainActor
final class SearchSuggestionsPanelController {
    private var panel: NSPanel?
    private weak var hostWindow: NSWindow?
    private var hostingView: NSHostingView<SearchSuggestionsDropdownView>?
    private var outsideClickMonitor: Any?

    func update(
        isVisible: Bool,
        anchorView: NSView?,
        appState: AppState,
        onSelect: @escaping (String) -> Void
    ) {
        guard isVisible, !appState.searchSuggestions.isEmpty else {
            hide()
            return
        }

        guard let resolved = resolveAnchorRect(anchorView: anchorView) else {
            hide()
            return
        }
        let (parentWindow, anchorOnScreen) = resolved

        let panel = ensurePanel(appState: appState, onSelect: onSelect)
        let rowCount = min(8, appState.searchSuggestions.count)
        let contentHeight = CGFloat(rowCount) * 34 + 12

        let width = max(320, anchorOnScreen.width)
        let origin = NSPoint(
            x: anchorOnScreen.minX,
            y: anchorOnScreen.minY - contentHeight - 8
        )
        let frame = NSRect(origin: origin, size: NSSize(width: width, height: contentHeight))

        if hostWindow !== parentWindow {
            if let oldParent = hostWindow, panel.parent === oldParent {
                oldParent.removeChildWindow(panel)
            }
            parentWindow.addChildWindow(panel, ordered: .above)
            hostWindow = parentWindow
        }

        hostingView?.rootView = SearchSuggestionsDropdownView(
            appState: appState,
            onSelect: onSelect
        )
        panel.setFrame(frame, display: true)
        if !panel.isVisible {
            panel.orderFront(nil)
        }
        installOutsideClickMonitorIfNeeded(appState: appState, anchorScreenRect: anchorOnScreen)
    }

    func hide() {
        removeOutsideClickMonitor()
        guard let panel, panel.isVisible else { return }
        if let parent = panel.parent {
            parent.removeChildWindow(panel)
        }
        hostWindow = nil
        panel.orderOut(nil)
    }

    private func resolveAnchorRect(anchorView: NSView?) -> (NSWindow, NSRect)? {
        if let anchorView,
           let window = anchorView.window,
           anchorView.bounds.width > 40,
           anchorView.bounds.height > 10 {
            let inWin = anchorView.convert(anchorView.bounds, to: nil)
            let onScreen = window.convertToScreen(inWin)
            return (window, onScreen)
        }

        // Fallback for NSToolbar-hosted SwiftUI views: locate the active search NSTextField in the window frame
        guard let window = anchorView?.window ?? NSApp.keyWindow ?? NSApp.mainWindow else {
            return nil
        }
        if let root = window.contentView?.superview,
           let searchField = findToolbarSearchField(in: root) {
            let inWin = searchField.convert(searchField.bounds, to: nil)
            var onScreen = window.convertToScreen(inWin)
            // Expand slightly to include icon & padding around the TextField
            onScreen.origin.x -= 28
            onScreen.size.width += 48
            onScreen.origin.y -= 4
            onScreen.size.height += 8
            return (window, onScreen)
        }

        // Last resort: top-center under the window titlebar
        let winFrame = window.frame
        let fallbackWidth: CGFloat = 340
        let fallback = NSRect(
            x: winFrame.midX - fallbackWidth * 0.5,
            y: winFrame.maxY - 46,
            width: fallbackWidth,
            height: 28
        )
        return (window, fallback)
    }

    private func findToolbarSearchField(in view: NSView) -> NSTextField? {
        if let tf = view as? NSTextField,
           tf.isEditable,
           tf.placeholderString?.contains("Search YouTube") == true {
            return tf
        }
        for sub in view.subviews {
            if let found = findToolbarSearchField(in: sub) {
                return found
            }
        }
        return nil
    }

    private func installOutsideClickMonitorIfNeeded(appState: AppState, anchorScreenRect: NSRect) {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self, weak appState] event in
            guard let self, let appState, appState.isSuggestionsVisible else { return event }
            if let panel = self.panel, event.window === panel {
                return event
            }
            if let win = event.window {
                let ptScreen = win.convertPoint(toScreen: event.locationInWindow)
                if anchorScreenRect.insetBy(dx: -12, dy: -12).contains(ptScreen) {
                    return event
                }
            }
            appState.dismissSuggestions()
            self.hide()
            return event
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }

    private func ensurePanel(
        appState: AppState,
        onSelect: @escaping (String) -> Void
    ) -> NSPanel {
        if let existing = panel {
            return existing
        }

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 220),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.level = .floating
        newPanel.hasShadow = true
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear

        let host = NSHostingView(
            rootView: SearchSuggestionsDropdownView(appState: appState, onSelect: onSelect)
        )
        host.translatesAutoresizingMaskIntoConstraints = false

        let container: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 14
            glass.style = .regular
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = true
            }
            glass.contentView = host
            container = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .popover
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = 14
            blur.layer?.masksToBounds = true
            blur.layer?.borderWidth = 1
            blur.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
            blur.addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
                host.topAnchor.constraint(equalTo: blur.topAnchor),
                host.bottomAnchor.constraint(equalTo: blur.bottomAnchor)
            ])
            container = blur
        }

        newPanel.contentView = container
        self.hostingView = host
        self.panel = newPanel
        return newPanel
    }
}
#endif

struct SearchSuggestionsDropdownView: View {
    @ObservedObject var appState: AppState
    let onSelect: (String) -> Void

    @State private var hoveredIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(appState.searchSuggestions.enumerated()), id: \.offset) { index, suggestion in
                let isSelected = appState.highlightedSuggestionIndex == index || hoveredIndex == index
                Button {
                    onSelect(suggestion)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .frame(width: 16)
                        Text(suggestion)
                            .font(.system(size: 13))
                            .lineLimit(1)
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredIndex = hovering ? index : (hoveredIndex == index ? nil : hoveredIndex)
                }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
