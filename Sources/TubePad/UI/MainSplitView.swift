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
    #if os(macOS)
    @State private var searchAnchorView: NSView?
    @State private var suggestionsController = SearchSuggestionsPanelController()
    #elseif os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    var body: some View {
        #if os(macOS)
        regularSplitRoot
        #elseif os(iOS)
        Group {
            if horizontalSizeClass == .compact {
                iosCompactPhoneRoot
            } else {
                ipadGlassDockRoot
            }
        }
        .onChange(of: appState.searchFocusTrigger) { _, _ in
            appState.isSearchPresented = true
        }
        .onChange(of: appState.searchQuery) { _, newValue in
            appState.updateSearchSuggestions(for: newValue)
        }
        .onChange(of: appState.isViewingPlayer) { _, _ in
            webSession.syncPlayerPresentationModes()
            webSession.syncNavigationAvailability()
        }
        .onChange(of: appState.isPiPActive) { _, _ in
            webSession.syncPlayerPresentationModes()
        }
        .sheet(
            isPresented: Binding(
                get: { appState.oauthPopupWebView != nil },
                set: { isPresented in
                    if !isPresented {
                        webSession.closeOAuthPopup()
                    }
                }
            )
        ) {
            if let popupWebView = appState.oauthPopupWebView {
                NavigationStack {
                    WebViewContainer(webView: popupWebView)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle("Sign in to YouTube")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") {
                                    webSession.closeOAuthPopup()
                                }
                            }
                        }
                }
                .preferredColorScheme(appState.themePreference.preferredColorScheme)
            }
        }
        .sheet(isPresented: $appState.isSearchPresented) {
            IOSSearchSheetView(appState: appState, webSession: webSession)
        }
        .sheet(isPresented: $appState.isBraveShieldSheetPresented) {
            BraveShieldSheetView(appState: appState, webSession: webSession, filterManager: filterManager)
        }
        .sheet(isPresented: $appState.isExploreSheetPresented) {
            IOSExploreSheetView(appState: appState, webSession: webSession)
        }
        .sheet(isPresented: $appState.isAccountSheetPresented) {
            NavigationStack {
                IOSYouHubView(appState: appState, webSession: webSession, filterManager: filterManager)
                    .navigationTitle("You & Preferences")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { appState.isAccountSheetPresented = false }
                        }
                    }
            }
            .preferredColorScheme(appState.themePreference.preferredColorScheme)
        }
        .alert("Shorts Blocked by Brave Shield", isPresented: $appState.isShortsBlockedPromptPresented) {
            Button("Allow Shorts") {
                filterManager.preferences.blockShorts = false
                appState.selectTab(.shorts, webSession: webSession)
            }
            Button("Brave Shields Settings") {
                appState.isBraveShieldSheetPresented = true
            }
            Button("Keep Blocked", role: .cancel) {}
        } message: {
            Text("Brave Shield currently blocks YouTube Shorts. Disable \"Block YouTube Shorts\" to browse the vertical Shorts feed.")
        }
        .alert("Time for a Break", isPresented: $appState.showBreakReminder) {
            Button("Keep Watching") {
                appState.sessionWatchSeconds = 0
                webSession.togglePlayPause()
            }
            Button("OK", role: .cancel) {
                appState.sessionWatchSeconds = 0
            }
        } message: {
            Text("You've been watching for \(appState.dailyWatchReminderMinutes) minutes. Take a quick break when you're ready.")
        }
        #endif
    }

    #if os(macOS)
    private var regularSplitRoot: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                appState: appState,
                webSession: webSession,
                filterManager: filterManager
            )
        } detail: {
            VStack(spacing: 0) {
                #if os(iOS)
                iosSearchHeaderBar
                if appState.selectedTab == .home && !appState.isViewingPlayer {
                    IOSCategoryChipBar(appState: appState, webSession: webSession)
                }
                #endif

                ZStack {
                    #if os(iOS)
                    appState.themePreference.canvasColor
                    #else
                    Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255)
                    #endif

                    // Browse / Feed WebView (hidden behind dark gray backdrop until first paint CSS commits at didFinish)
                    #if os(macOS)
                    WebViewContainer(webView: webSession.browseWebView)
                        .opacity(appState.selectedTab == .filterSettings || appState.isViewingPlayer || !appState.isBrowseReady ? 0 : 1)
                        .allowsHitTesting(appState.selectedTab != .filterSettings && !appState.isViewingPlayer)
                    #elseif os(iOS)
                    WebViewContainer(
                        webView: webSession.browseWebView,
                        isHiddenInContainer: appState.selectedTab == .filterSettings || appState.isViewingPlayer
                    )
                    .opacity(appState.isBrowseReady ? 1 : 0)
                    .zIndex(0)
                    #endif

                    if appState.selectedTab != .filterSettings && !appState.isViewingPlayer && !appState.isBrowseReady {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.white.opacity(0.75))
                            .allowsHitTesting(false)
                    }

                    // Filter Settings View
                    if appState.selectedTab == .filterSettings && !appState.isViewingPlayer {
                        FilterSettingsView(filterManager: filterManager)
                            .transition(.opacity)
                            .zIndex(1)
                    }

                    // Persistent Player WebView (Full-bleed when watching, docked bottom-right when browsing)
                    #if os(macOS)
                    PlayerDockableContainer(appState: appState, webSession: webSession)
                    #elseif os(iOS)
                    PlayerDockableContainer(appState: appState, webSession: webSession)
                        .zIndex(appState.hasActiveVideo ? 2 : -1)
                    #endif

                    #if os(iOS)
                    if appState.isSuggestionsVisible && !appState.searchSuggestions.isEmpty {
                        Color.black.opacity(0.001)
                            .ignoresSafeArea()
                            .onTapGesture {
                                appState.dismissSuggestions()
                                isSearchFocused = false
                            }

                        VStack(spacing: 0) {
                            SearchSuggestionsDropdownView(appState: appState) { selected in
                                appState.selectSuggestion(selected, webSession: webSession)
                                isSearchFocused = false
                            }
                            .frame(maxWidth: 560)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(.white.opacity(0.16), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.35), radius: 20, x: 0, y: 10)
                            .padding(.top, 6)
                            .padding(.horizontal, 16)

                            Spacer()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .zIndex(5)
                    }
                    #endif
                }
            }
            #if os(iOS)
            .background(appState.themePreference.canvasColor)
            .toolbarColorScheme(.dark, for: .navigationBar)
            #else
            .background(Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255))
            #endif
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

            #if os(macOS)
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
                .frame(minWidth: 200, idealWidth: 340, maxWidth: 440)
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
            #endif

            ToolbarItemGroup(placement: .primaryAction) {
                #if os(macOS)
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
                #elseif os(iOS)
                Button {
                    if appState.isViewingPlayer {
                        webSession.dockMiniPlayer()
                    } else {
                        webSession.expandMiniPlayer()
                    }
                } label: {
                    Label(
                        appState.isViewingPlayer ? "Mini-Player" : "Now Playing",
                        systemImage: appState.isViewingPlayer ? "rectangle.bottomthird.inset.filled" : "play.rectangle.fill"
                    )
                }
                .disabled(!appState.hasActiveVideo)

                Button {
                    webSession.togglePiP()
                } label: {
                    Label("Picture in Picture", systemImage: appState.isPiPActive ? "pip.exit" : "pip.enter")
                }
                .disabled(!appState.hasActiveVideo)

                AirPlayPickerButton(tintColor: .white)
                    .frame(width: 28, height: 28)

                Button {
                    appState.isAccountSheetPresented = true
                } label: {
                    Image(systemName: appState.isIncognito ? "eyeglasses" : "person.crop.circle")
                        .foregroundStyle(appState.isIncognito ? .orange : .primary)
                }

                Button {
                    appState.isBraveShieldSheetPresented = true
                } label: {
                    Image(systemName: filterManager.preferences.coreAdsEnabled ? "shield.checkered" : "shield.slash")
                        .foregroundStyle(filterManager.preferences.coreAdsEnabled ? .orange : .secondary)
                }
                #else
                Button {
                    appState.selectTab(.filterSettings, webSession: webSession)
                } label: {
                    Image(systemName: filterManager.preferences.coreAdsEnabled ? "shield.lefthalf.filled" : "shield.slash")
                        .foregroundStyle(filterManager.preferences.coreAdsEnabled ? .green : .orange)
                }
                .help("Brave Filter Settings")
                #endif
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
        #if os(macOS)
        .onChange(of: searchAnchorView) { _, _ in
            syncSuggestionsPanel()
        }
        #endif
        .onChange(of: appState.isViewingPlayer) { _, _ in
            webSession.syncPlayerPresentationModes()
            webSession.syncNavigationAvailability()
        }
        .onChange(of: appState.isPiPActive) { _, _ in
            webSession.syncPlayerPresentationModes()
        }
        #if os(macOS)
        .background(
            WindowLifecycleAccessor { window in
                webSession.attachWindowLifecycleObservers(for: window)
            }
        )
        #elseif os(iOS)
        .sheet(
            isPresented: Binding(
                get: { appState.oauthPopupWebView != nil },
                set: { isPresented in
                    if !isPresented {
                        webSession.closeOAuthPopup()
                    }
                }
            )
        ) {
            if let popupWebView = appState.oauthPopupWebView {
                NavigationStack {
                    WebViewContainer(webView: popupWebView)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle("Sign in to YouTube")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") {
                                    webSession.closeOAuthPopup()
                                }
                            }
                        }
                }
                .preferredColorScheme(.dark)
            }
        }
        #endif
    }
    #endif

    private func syncSuggestionsPanel() {
        #if os(macOS)
        suggestionsController.update(
            isVisible: appState.isSuggestionsVisible,
            anchorView: searchAnchorView,
            appState: appState
        ) { selected in
            appState.selectSuggestion(selected, webSession: webSession)
            isSearchFocused = false
        }
        #endif
    }

    #if os(iOS)
    private var ipadGlassDockRoot: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if !appState.isViewingPlayer {
                    IPadTopChromeBar(
                        appState: appState,
                        webSession: webSession,
                        filterManager: filterManager
                    )
                }

                if appState.selectedTab == .home && !appState.isViewingPlayer {
                    IOSCategoryChipBar(appState: appState, webSession: webSession)
                }

                ZStack {
                    (appState.isViewingPlayer ? Color.black : appState.themePreference.canvasColor)
                        .ignoresSafeArea(edges: .bottom)

                    WebViewContainer(
                        webView: webSession.browseWebView,
                        isHiddenInContainer: appState.selectedTab == .filterSettings || appState.isViewingPlayer
                    )
                    .ignoresSafeArea(edges: .bottom)
                    .opacity(appState.isBrowseReady ? 1 : 0)
                    .zIndex(0)

                    if appState.selectedTab != .filterSettings && !appState.isViewingPlayer && !appState.isBrowseReady {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.white.opacity(0.75))
                            .allowsHitTesting(false)
                    }

                    if appState.selectedTab == .filterSettings && !appState.isViewingPlayer {
                        FilterSettingsView(filterManager: filterManager)
                            .transition(.opacity)
                            .zIndex(1)
                    }

                    PlayerDockableContainer(appState: appState, webSession: webSession)
                        .zIndex(appState.hasActiveVideo ? 2 : -1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background((appState.isViewingPlayer ? Color.black : appState.themePreference.canvasColor).ignoresSafeArea())

            if !appState.isViewingPlayer {
                IPadFloatingGlassTabDock(appState: appState, webSession: webSession)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .background((appState.isViewingPlayer ? Color.black : appState.themePreference.canvasColor).ignoresSafeArea())
    }

    private var iosCompactPhoneRoot: some View {
        VStack(spacing: 0) {
            // Compact Top Bar (YouTube badge, Incognito indicator, AirPlay, Brave Shield, Search)
            HStack(spacing: 12) {
                if appState.canGoBack && !appState.isViewingPlayer {
                    Button {
                        webSession.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                }

                HStack(spacing: 6) {
                    Image(systemName: "play.rectangle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.red)
                    Text("YouTube")
                        .font(.headline.weight(.bold))
                    if appState.isIncognito {
                        Text("Incognito")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.orange.opacity(0.22), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }

                Spacer()

                AirPlayPickerButton(tintColor: .white)
                    .frame(width: 28, height: 28)

                Button {
                    appState.isBraveShieldSheetPresented = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: filterManager.preferences.coreAdsEnabled ? "shield.checkered" : "shield.slash")
                            .foregroundStyle(filterManager.preferences.coreAdsEnabled ? .orange : .secondary)
                        if filterManager.preferences.coreAdsEnabled {
                            Text("\(max(1, filterManager.stats.networkRuleCount + filterManager.stats.cosmeticSelectorCount))")
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    appState.isSearchPresented = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(appState.themePreference.canvasColor)

            if appState.selectedTab == .home && !appState.isViewingPlayer {
                IOSCategoryChipBar(appState: appState, webSession: webSession)
            }

            // Main Canvas (Browse WebView / You Hub / Filter Settings / Player)
            ZStack {
                appState.themePreference.canvasColor

                WebViewContainer(
                    webView: webSession.browseWebView,
                    isHiddenInContainer: appState.selectedTab == .filterSettings || appState.selectedTab == .you || appState.isViewingPlayer
                )
                .opacity(appState.isBrowseReady ? 1 : 0)
                .zIndex(0)

                if appState.selectedTab != .filterSettings && appState.selectedTab != .you && !appState.isViewingPlayer && !appState.isBrowseReady {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(.white.opacity(0.75))
                        .allowsHitTesting(false)
                }

                if appState.selectedTab == .you && !appState.isViewingPlayer {
                    IOSYouHubView(appState: appState, webSession: webSession, filterManager: filterManager)
                        .zIndex(1)
                } else if appState.selectedTab == .filterSettings && !appState.isViewingPlayer {
                    FilterSettingsView(filterManager: filterManager)
                        .zIndex(1)
                }

                PlayerDockableContainer(appState: appState, webSession: webSession)
                    .zIndex(appState.hasActiveVideo && appState.isViewingPlayer ? 2 : -1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if appState.hasActiveVideo && !appState.isViewingPlayer {
                IOSCompactDockedMiniBar(appState: appState, webSession: webSession)
            }

            // Bottom Tab Bar (Home, Shorts, Explore, Subscriptions, You)
            HStack(spacing: 0) {
                compactTabItem(title: "Home", icon: "house.fill", selected: appState.selectedTab == .home && appState.activeExploreDestination == nil && !appState.isViewingPlayer) {
                    appState.selectTab(.home, webSession: webSession)
                }
                compactTabItem(title: "Shorts", icon: "play.square.stack.fill", selected: appState.selectedTab == .shorts && !appState.isViewingPlayer) {
                    appState.selectTab(.shorts, webSession: webSession)
                }
                compactTabItem(title: "Explore", icon: "safari.fill", selected: appState.activeExploreDestination != nil && !appState.isViewingPlayer) {
                    appState.isExploreSheetPresented = true
                }
                compactTabItem(title: "Subscriptions", icon: "rectangle.stack.person.crop.fill", selected: appState.selectedTab == .subscriptions && !appState.isViewingPlayer) {
                    appState.selectTab(.subscriptions, webSession: webSession)
                }
                compactTabItem(title: "You", icon: "person.crop.circle.fill", selected: appState.selectedTab == .you && !appState.isViewingPlayer) {
                    appState.selectTab(.you, webSession: webSession)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 4)
            .background(.ultraThinMaterial)
            .overlay(alignment: .top) {
                Divider().opacity(0.25)
            }
        }
        .background(appState.themePreference.canvasColor)
    }

    private func compactTabItem(title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            appState.triggerHaptic(.light)
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: selected ? .bold : .regular))
                Text(title)
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? .white : .secondary)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var iosSearchHeaderBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 14, weight: .medium))

                TextField("Search YouTube", text: $appState.searchQuery)
                    .textFieldStyle(.plain)
                    .submitLabel(.search)
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.never)
                    .focused($isSearchFocused)
                    .onSubmit {
                        appState.confirmSearch(webSession: webSession)
                        isSearchFocused = false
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

                    Button {
                        appState.confirmSearch(webSession: webSession)
                        isSearchFocused = false
                    } label: {
                        Text("Search")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 520)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            )

            Button {
                appState.isSearchPresented = true
            } label: {
                Image(systemName: appState.searchFilters.isDefault ? "mic.and.signal.meter" : "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(appState.searchFilters.isDefault ? .white : .orange)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Voice Search, History & Search Filters")
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(appState.themePreference.canvasColor)
    }
    #endif
}

#if os(macOS)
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
#endif
