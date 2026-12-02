import SwiftUI
import TubePadCore

/// Root iPad-style `NavigationSplitView` coordinating sidebar navigation, search toolbar,
/// browse view, Filter Settings, and the dockable Mini-Player / PiP surface.
struct MainSplitView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager
    @ObservedObject var filterManager: FilterListManager

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @FocusState private var isSearchFocused: Bool
    @State private var searchAnchorView: NSView?
    @State private var suggestionsController = SearchSuggestionsPanelController()

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                appState: appState,
                webSession: webSession,
                filterManager: filterManager
            )
        } detail: {
            ZStack {
                Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255)

                // Browse / Feed WebView (hidden behind dark gray backdrop until first paint CSS commits at didFinish)
                WebViewContainer(webView: webSession.browseWebView)
                    .opacity(appState.selectedTab == .filterSettings || appState.isViewingPlayer || !appState.isBrowseReady ? 0 : 1)
                    .allowsHitTesting(appState.selectedTab != .filterSettings && !appState.isViewingPlayer)

                if appState.selectedTab != .filterSettings && !appState.isViewingPlayer && !appState.isBrowseReady {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(.white.opacity(0.75))
                }

                // Filter Settings View
                if appState.selectedTab == .filterSettings && !appState.isViewingPlayer {
                    FilterSettingsView(filterManager: filterManager)
                        .transition(.opacity)
                }

                // Persistent Player WebView (Full-bleed when watching, docked bottom-right when browsing)
                PlayerDockableContainer(appState: appState, webSession: webSession)
            }
            .background(Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    webSession.goBack()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!appState.canGoBack)
                .help("Back / Previous Video (⌘[)")

                Button {
                    webSession.goForward()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!appState.canGoForward)
                .help("Forward / Next Video (⌘])")

                Button {
                    webSession.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Reload")
            }

            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 13))
                    TextField("Search YouTube (⌘F)", text: $appState.searchQuery)
                        .textFieldStyle(.plain)
                        .focused($isSearchFocused)
                        .onSubmit {
                            appState.confirmSearch(webSession: webSession)
                        }
                        .onKeyPress(.downArrow) {
                            appState.moveSuggestionSelection(delta: 1)
                            return .handled
                        }
                        .onKeyPress(.upArrow) {
                            appState.moveSuggestionSelection(delta: -1)
                            return .handled
                        }
                        .onKeyPress(.escape) {
                            appState.dismissSuggestions()
                            return .handled
                        }
                    if !appState.searchQuery.isEmpty {
                        Button {
                            appState.searchQuery = ""
                            appState.dismissSuggestions()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(minWidth: 260, idealWidth: 340, maxWidth: 440)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .background(
                    SearchAnchorResolver { view in
                        if searchAnchorView !== view {
                            searchAnchorView = view
                        }
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.primary.opacity(0.1), lineWidth: 1)
                )
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if appState.hasActiveVideo {
                    if appState.isViewingPlayer {
                        Button {
                            webSession.dockMiniPlayer()
                        } label: {
                            Label("Mini-Player", systemImage: "rectangle.bottomthird.inset.filled")
                        }
                        .help("Dock to Mini-Player")
                    } else {
                        Button {
                            webSession.expandMiniPlayer()
                        } label: {
                            Label("Now Playing", systemImage: "play.rectangle.fill")
                        }
                        .help("Expand Active Video")
                    }

                    Button {
                        webSession.togglePiP()
                    } label: {
                        Label("Picture in Picture", systemImage: appState.isPiPActive ? "pip.exit" : "pip.enter")
                    }
                    .help("Picture-in-Picture (P)")

                    Button {
                        webSession.toggleFullscreen()
                    } label: {
                        Label("Fullscreen", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .help("Fullscreen (F)")
                }

                Button {
                    appState.selectTab(.filterSettings, webSession: webSession)
                } label: {
                    Image(systemName: filterManager.preferences.coreAdsEnabled ? "shield.lefthalf.filled" : "shield.slash")
                        .foregroundStyle(filterManager.preferences.coreAdsEnabled ? .green : .orange)
                }
                .help("Brave Filter Settings")
            }
        }
        .onChange(of: appState.searchFocusTrigger) { _, _ in
            isSearchFocused = true
            if !appState.searchSuggestions.isEmpty {
                appState.isSuggestionsVisible = true
            }
            syncSuggestionsPanel()
        }
        .onChange(of: appState.searchQuery) { _, newValue in
            appState.updateSearchSuggestions(for: newValue)
        }
        .onChange(of: appState.searchSuggestions) { _, _ in
            syncSuggestionsPanel()
        }
        .onChange(of: appState.highlightedSuggestionIndex) { _, _ in
            syncSuggestionsPanel()
        }
        .onChange(of: appState.isSuggestionsVisible) { _, _ in
            syncSuggestionsPanel()
        }
        .onChange(of: searchAnchorView) { _, _ in
            syncSuggestionsPanel()
        }
        .onChange(of: appState.isViewingPlayer) { _, _ in
            webSession.syncPlayerPresentationModes()
            webSession.syncNavigationAvailability()
        }
        .onChange(of: appState.isPiPActive) { _, _ in
            webSession.syncPlayerPresentationModes()
        }
        .background(
            WindowLifecycleAccessor { window in
                webSession.attachWindowLifecycleObservers(for: window)
            }
        )
    }

    private func syncSuggestionsPanel() {
        suggestionsController.update(
            isVisible: appState.isSuggestionsVisible,
            anchorView: searchAnchorView,
            appState: appState
        ) { selected in
            appState.selectSuggestion(selected, webSession: webSession)
            isSearchFocused = false
        }
    }
}

private struct SearchAnchorResolver: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { [weak view] in
            if let view { onResolve(view) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            if let nsView { onResolve(nsView) }
        }
    }
}

private struct WindowLifecycleAccessor: NSViewRepresentable {
    let onResolveWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window {
                onResolveWindow(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            if let window = nsView?.window {
                onResolveWindow(window)
            }
        }
    }
}
