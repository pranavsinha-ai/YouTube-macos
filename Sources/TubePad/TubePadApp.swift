import AppKit
import SwiftUI
import TubePadCore

@main
struct TubePadApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState: AppState
    @StateObject private var webSession: WebSessionManager

    private let keyboardMonitor = KeyboardMonitor()

    init() {
        let filterManager = FilterListManager()
        let state = AppState(filterManager: filterManager)
        let session = WebSessionManager(appState: state)
        _appState = StateObject(wrappedValue: state)
        _webSession = StateObject(wrappedValue: session)
    }

    var body: some Scene {
        WindowGroup("YouTube") {
            MainSplitView(
                appState: appState,
                webSession: webSession,
                filterManager: appState.filterManager
            )
            .frame(minWidth: 960, minHeight: 640)
            .task {
                await appState.filterManager.bootstrap()
                webSession.loadInitialHome()
                keyboardMonitor.start(appState: appState, webSession: webSession)
            }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .sidebar) {
                Button("Find / Search YouTube") {
                    appState.triggerSearchFocus()
                }
                .keyboardShortcut("f", modifiers: .command)
            }
            CommandMenu("Playback") {
                Button("Play / Pause") {
                    webSession.togglePlayPause()
                }
                .disabled(!appState.hasActiveVideo)

                Button("Previous Video") {
                    webSession.previousVideo()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!appState.hasActiveVideo)

                Button("Next Video") {
                    webSession.nextVideo()
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!appState.hasActiveVideo)

                Button("Toggle Picture-in-Picture") {
                    webSession.togglePiP()
                }
                .disabled(!appState.hasActiveVideo)

                Button("Toggle Fullscreen") {
                    webSession.toggleFullscreen()
                }
                .disabled(!appState.hasActiveVideo)

                Divider()

                Button(appState.isViewingPlayer ? "Dock to Mini-Player" : "Expand Mini-Player") {
                    if appState.isViewingPlayer {
                        webSession.dockMiniPlayer()
                    } else {
                        webSession.expandMiniPlayer()
                    }
                }
                .disabled(!appState.hasActiveVideo)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = iconImage
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            sender.windows.first?.makeKeyAndOrderFront(nil)
        }
        return true
    }
}
