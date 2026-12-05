import Foundation

#if os(macOS)
import AppKit

/// Installs macOS keyboard shortcuts (`Space`, `F`, `P`, `Cmd+F`, `Cmd+[`, `Cmd+]`)
/// and mini-player double-click expansion while respecting active text inputs.
@MainActor
final class KeyboardMonitor {
    private var keyMonitor: Any?
    private var mouseMonitor: Any?

    func start(appState: AppState, webSession: WebSessionManager) {
        stop()

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            guard event.clickCount == 2,
                  appState.hasActiveVideo,
                  !appState.isViewingPlayer,
                  !appState.isPiPActive,
                  let window = event.window,
                  window === webSession.playerWebView.window else {
                return event
            }
            let pt = webSession.playerWebView.convert(event.locationInWindow, from: nil)
            if webSession.playerWebView.bounds.contains(pt) {
                webSession.expandMiniPlayer()
                return nil
            }
            return event
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // Cmd+F focuses native search bar
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
                appState.triggerSearchFocus()
                return nil
            }

            // Cmd+[ / Cmd+] navigate backward and forward (last/next video or browse history)
            if flags == .command, event.charactersIgnoringModifiers == "[" {
                webSession.goBack()
                return nil
            }
            if flags == .command, event.charactersIgnoringModifiers == "]" {
                webSession.goForward()
                return nil
            }

            // Skip single-key shortcuts while typing in a native SwiftUI text field,
            // but intercept Up/Down/Escape for the search auto-suggest dropdown when open
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView || responder is NSText {
                if appState.isSuggestionsVisible {
                    if event.keyCode == 125 { // Down arrow
                        appState.moveSuggestionSelection(delta: 1)
                        return nil
                    } else if event.keyCode == 126 { // Up arrow
                        appState.moveSuggestionSelection(delta: -1)
                        return nil
                    } else if event.keyCode == 53 { // Escape
                        appState.dismissSuggestions()
                        return nil
                    }
                }
                return event
            }

            guard flags.isEmpty else { return event }
            let key = event.charactersIgnoringModifiers?.lowercased()
            let isSpace = event.keyCode == 49
            let isF = key == "f"
            let isP = key == "p"
            guard isSpace || isF || isP else { return event }

            // Check if focus is inside the player WebView itself (YouTube handles Space/F natively there,
            // and ScriptletBuilder handles P in capture phase).
            let responderView = NSApp.keyWindow?.firstResponder as? NSView
            let isInsidePlayerWebView = responderView?.isDescendant(of: webSession.playerWebView) ?? false
            if isInsidePlayerWebView {
                return event
            }

            // When focus is in sidebar or browse pane while a video is active, route Space/F/P cleanly
            webSession.isFocusedInHTMLTextInput { isTyping in
                guard !isTyping else { return }
                if isSpace && appState.hasActiveVideo {
                    webSession.togglePlayPause()
                } else if isF && appState.hasActiveVideo {
                    webSession.toggleFullscreen()
                } else if isP && appState.hasActiveVideo {
                    webSession.togglePiP()
                }
            }
            return (isSpace && appState.hasActiveVideo && appState.isViewingPlayer) ? nil : event
        }
    }

    func stop() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
    }
}

#else

/// Placeholder monitor on iPadOS where hardware keyboard shortcuts are handled by SwiftUI `.commands`
/// and touch gestures handle Mini-Player interactions.
@MainActor
final class KeyboardMonitor {
    func start(appState: AppState, webSession: WebSessionManager) {}
    func stop() {}
}
#endif
