import SwiftUI
import TubePadCore

#if os(macOS)
import AppKit
#elseif os(iOS)
import AVFoundation
import UIKit
#endif

@main
struct TubePadApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #elseif os(iOS)
    @UIApplicationDelegateAdaptor(IOSAppDelegate.self) private var iosAppDelegate
    @Environment(\.scenePhase) private var scenePhase
    #endif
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
            #if os(macOS)
            .frame(minWidth: 960, minHeight: 640)
            #else
            .preferredColorScheme(appState.themePreference.preferredColorScheme)
            .onChange(of: scenePhase) { _, newPhase in
                webSession.handleScenePhaseChange(newPhase)
            }
            #endif
            .task {
                await appState.filterManager.bootstrap()
                webSession.loadInitialHome()
                keyboardMonitor.start(appState: appState, webSession: webSession)
            }
        }
        #if os(macOS)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        #endif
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

#if os(macOS)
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
#endif

#if os(iOS)
final class IOSAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        WebSessionManager.configureAudioSession()
        return true
    }
}
#endif
