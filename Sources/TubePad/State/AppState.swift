import Foundation
import SwiftUI
import TubePadCore
import WebKit

/// Top-level iPad-style navigation tabs in TubePad's sidebar.
public enum SidebarTab: String, CaseIterable, Identifiable {
    case home
    case shorts
    case subscriptions
    case you
    case filterSettings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: return "Home"
        case .shorts: return "Shorts"
        case .subscriptions: return "Subscriptions"
        case .you: return "You"
        case .filterSettings: return "Filter Settings"
        }
    }

    public var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .shorts: return "play.square.stack.fill"
        case .subscriptions: return "rectangle.stack.person.crop.fill"
        case .you: return "person.crop.circle.fill"
        case .filterSettings: return "shield.lefthalf.filled"
        }
    }

    public var destinationURL: URL? {
        switch self {
        case .home: return URL(string: "https://www.youtube.com/")
        case .shorts: return URL(string: "https://www.youtube.com/shorts")
        case .subscriptions: return URL(string: "https://www.youtube.com/feed/subscriptions")
        case .you: return URL(string: "https://www.youtube.com/feed/you")
        case .filterSettings: return nil
        }
    }
}

/// Represents a subscribed channel or playlist synced from YouTube's sidebar DOM.
public struct SidebarLinkItem: Identifiable, Hashable {
    public let id: String
    public let title: String
    public let url: URL

    public init(title: String, pathOrURL: String) {
        self.title = title
        if let full = URL(string: pathOrURL), full.scheme != nil {
            self.url = full
        } else {
            let normalizedPath = pathOrURL.hasPrefix("/") ? pathOrURL : "/\(pathOrURL)"
            self.url = URL(string: "https://www.youtube.com\(normalizedPath)") ?? URL(string: "https://www.youtube.com/")!
        }
        self.id = self.url.absoluteString
    }
}

/// Represents a topic/category tag (e.g. All, Music, Gaming) shown in the left sidebar.
public struct TopicTagItem: Identifiable, Hashable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let fallbackURL: URL

    public init(title: String, systemImage: String? = nil, fallbackURL: URL? = nil) {
        self.id = title.lowercased()
        self.title = title
        self.systemImage = systemImage ?? Self.icon(for: title)
        self.fallbackURL = fallbackURL ?? Self.defaultURL(for: title)
    }

    private static func icon(for title: String) -> String {
        switch title.lowercased() {
        case "all": return "sparkles"
        case "music": return "music.note"
        case "gaming": return "gamecontroller.fill"
        case "live": return "dot.radiowaves.left.and.right"
        case "news": return "newspaper.fill"
        case "sports": return "sportscourt.fill"
        case "podcasts": return "mic.fill"
        case "learning", "courses": return "graduationcap.fill"
        case "movies", "films": return "film.fill"
        case "fashion & beauty": return "bag.fill"
        default: return "tag.fill"
        }
    }

    private static func defaultURL(for title: String) -> URL {
        switch title.lowercased() {
        case "all": return URL(string: "https://www.youtube.com/")!
        case "music": return URL(string: "https://www.youtube.com/channel/UC-9-kyTW8ZkZNDHQJ6FgpwQ")!
        case "gaming": return URL(string: "https://www.youtube.com/gaming")!
        case "live": return URL(string: "https://www.youtube.com/channel/UC4R8DWoMoI7CAwX8_LjQHig")!
        case "news": return URL(string: "https://www.youtube.com/news")!
        case "sports": return URL(string: "https://www.youtube.com/sports")!
        case "podcasts": return URL(string: "https://www.youtube.com/podcasts")!
        case "learning", "courses": return URL(string: "https://www.youtube.com/learning")!
        default: return YouTubeURLRouter.searchURL(for: title)
        }
    }
}

/// Central observable state coordinating navigation, playback, mini-player docking, and Brave filters.
@MainActor
final class AppState: ObservableObject {
    @Published var selectedTab: SidebarTab = .home
    @Published var isViewingPlayer: Bool = false
    @Published var hasActiveVideo: Bool = false
    @Published var activeVideoTitle: String = ""
    @Published var activeChannelName: String = ""
    @Published var isPlaying: Bool = false {
        didSet { updateBackgroundPlaybackAssertion() }
    }
    @Published var isPiPActive: Bool = false
    @Published var activeVideoWidth: Int = 0
    @Published var activeVideoHeight: Int = 0
    @Published var searchQuery: String = ""
    @Published var searchFocusTrigger: Int = 0
    @Published var searchSuggestions: [String] = []
    @Published var highlightedSuggestionIndex: Int? = nil
    @Published var isSuggestionsVisible: Bool = false
    @Published var currentBrowseURLString: String = "https://www.youtube.com/"
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var isLoadingPage: Bool = false
    @Published var isBrowseReady: Bool = false
    @Published var isPlayerReady: Bool = false

    @Published var subscribedChannels: [SidebarLinkItem] = []
    @Published var selectedTopicTag: String = "All"
    @Published var topicTags: [TopicTagItem] = [
        TopicTagItem(title: "All"),
        TopicTagItem(title: "Music"),
        TopicTagItem(title: "Gaming"),
        TopicTagItem(title: "Live"),
        TopicTagItem(title: "News"),
        TopicTagItem(title: "Sports"),
        TopicTagItem(title: "Podcasts"),
        TopicTagItem(title: "Learning")
    ]
    @Published var playlists: [SidebarLinkItem] = [
        SidebarLinkItem(title: "Watch Later", pathOrURL: "/playlist?list=WL"),
        SidebarLinkItem(title: "Liked Videos", pathOrURL: "/playlist?list=LL"),
        SidebarLinkItem(title: "History", pathOrURL: "/feed/history")
    ]

    #if os(iOS)
    enum IOSThemePreference: String, CaseIterable, Identifiable {
        case darkGray = "Dark Gray"
        case oledBlack = "True OLED Black"
        case system = "System"

        var id: String { rawValue }

        var preferredColorScheme: ColorScheme? {
            switch self {
            case .darkGray, .oledBlack: return .dark
            case .system: return nil
            }
        }

        var canvasColor: Color {
            switch self {
            case .darkGray: return Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255)
            case .oledBlack: return .black
            case .system: return Color(uiColor: .systemBackground)
            }
        }
    }

    @Published var oauthPopupWebView: WKWebView?
    @Published var isSearchPresented: Bool = false
    @Published var isBraveShieldSheetPresented: Bool = false
    @Published var isAccountSheetPresented: Bool = false
    @Published var isExploreSheetPresented: Bool = false
    @Published var isShortsBlockedPromptPresented: Bool = false
    @Published var isVoiceSearchPresented: Bool = false
    @Published var activeExploreDestination: YouTubeExploreDestination? = nil
    @Published var searchFilters = YouTubeSearchFilterOptions()
    @Published var recentSearches: [String] = []
    @Published var isIncognito: Bool = false
    @Published var restrictedModeEnabled: Bool = false
    @Published var themePreference: IOSThemePreference = .darkGray {
        didSet {
            UserDefaults.standard.set(themePreference.rawValue, forKey: "dev.tubepad.iosTheme.v1")
        }
    }
    @Published var doubleTapSeekSeconds: Double = 10 {
        didSet {
            UserDefaults.standard.set(doubleTapSeekSeconds, forKey: "dev.tubepad.iosSeekSeconds.v1")
        }
    }
    @Published var isPlayerLocked: Bool = false
    @Published var isPlayerControlsVisible: Bool = false
    @Published var playbackSpeed: Double = 1.0
    @Published var ambientModeEnabled: Bool = true
    @Published var captionsEnabled: Bool = false
    @Published var statsForNerdsEnabled: Bool = false
    @Published var dailyWatchReminderMinutes: Int = 0 {
        didSet {
            UserDefaults.standard.set(dailyWatchReminderMinutes, forKey: "dev.tubepad.iosBreakMinutes.v1")
        }
    }
    @Published var sessionWatchSeconds: TimeInterval = 0
    @Published var showBreakReminder: Bool = false
    private static let recentSearchesKey = "dev.tubepad.iosRecentSearches.v1"
    #endif

    let filterManager: FilterListManager
    #if os(macOS)
    private var backgroundActivityToken: NSObjectProtocol?
    #endif
    private var suggestTask: Task<Void, Never>?
    private var suppressNextSuggestionFetch: Bool = false

    init(filterManager: FilterListManager? = nil) {
        self.filterManager = filterManager ?? FilterListManager()
        #if os(iOS)
        if let savedTheme = UserDefaults.standard.string(forKey: "dev.tubepad.iosTheme.v1"),
           let parsedTheme = IOSThemePreference(rawValue: savedTheme) {
            self.themePreference = parsedTheme
        }
        let savedSeek = UserDefaults.standard.double(forKey: "dev.tubepad.iosSeekSeconds.v1")
        if savedSeek >= 5 {
            self.doubleTapSeekSeconds = savedSeek
        }
        self.dailyWatchReminderMinutes = UserDefaults.standard.integer(forKey: "dev.tubepad.iosBreakMinutes.v1")
        if let savedHistory = UserDefaults.standard.stringArray(forKey: Self.recentSearchesKey) {
            self.recentSearches = savedHistory
        }
        #endif
    }

    func selectTab(_ tab: SidebarTab, webSession: WebSessionManager) {
        if tab == .shorts && filterManager.preferences.blockShorts {
            #if os(macOS)
            selectedTab = .home
            isViewingPlayer = false
            webSession.loadBrowseURL(SidebarTab.home.destinationURL!)
            #elseif os(iOS)
            isShortsBlockedPromptPresented = true
            #endif
            return
        }

        #if os(iOS)
        activeExploreDestination = nil
        #endif
        selectedTab = tab
        if tab == .filterSettings {
            // Dock active video to mini-player when entering Filter Settings
            if hasActiveVideo {
                isViewingPlayer = false
            }
            return
        }

        // Navigating to any browse tab docks active playback into the bottom-right mini-player
        if hasActiveVideo {
            isViewingPlayer = false
        }
        if let url = tab.destinationURL {
            webSession.loadBrowseURL(url)
        }
    }

    func openSidebarLink(_ item: SidebarLinkItem, webSession: WebSessionManager) {
        if hasActiveVideo {
            isViewingPlayer = false
        }
        if selectedTab == .filterSettings {
            selectedTab = .home
        }
        webSession.loadBrowseURL(item.url)
    }

    func selectTopicTag(_ tag: TopicTagItem, webSession: WebSessionManager) {
        selectedTopicTag = tag.title
        selectedTab = .home
        if hasActiveVideo {
            isViewingPlayer = false
        }
        webSession.selectTopicTag(tag)
    }

    func submitSearch(webSession: WebSessionManager) {
        dismissSuggestions()
        #if os(iOS)
        addRecentSearch(searchQuery)
        let url = YouTubeURLRouter.searchURL(for: searchQuery, filters: searchFilters)
        isSearchPresented = false
        activeExploreDestination = nil
        #else
        let url = YouTubeURLRouter.searchURL(for: searchQuery)
        #endif
        if hasActiveVideo {
            isViewingPlayer = false
        }
        if selectedTab == .filterSettings {
            selectedTab = .home
        }
        webSession.loadBrowseURL(url)
    }

    #if os(iOS)
    func openExplore(_ destination: YouTubeExploreDestination, webSession: WebSessionManager) {
        activeExploreDestination = destination
        selectedTab = .home
        if hasActiveVideo {
            isViewingPlayer = false
        }
        webSession.loadBrowseURL(destination.url)
    }

    func addRecentSearch(_ rawQuery: String) {
        guard !isIncognito else { return }
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = recentSearches.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        if updated.count > 20 {
            updated = Array(updated.prefix(20))
        }
        recentSearches = updated
        UserDefaults.standard.set(updated, forKey: Self.recentSearchesKey)
    }

    func removeRecentSearch(_ query: String) {
        recentSearches.removeAll { $0 == query }
        UserDefaults.standard.set(recentSearches, forKey: Self.recentSearchesKey)
    }

    func clearRecentSearches() {
        recentSearches.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.recentSearchesKey)
    }

    func triggerHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.impactOccurred()
    }
    #endif

    func confirmSearch(webSession: WebSessionManager) {
        if let idx = highlightedSuggestionIndex,
           searchSuggestions.indices.contains(idx) {
            suppressNextSuggestionFetch = true
            searchQuery = searchSuggestions[idx]
        }
        submitSearch(webSession: webSession)
    }

    func selectSuggestion(_ suggestion: String, webSession: WebSessionManager) {
        suppressNextSuggestionFetch = true
        searchQuery = suggestion
        submitSearch(webSession: webSession)
    }

    func updateSearchSuggestions(for query: String) {
        if suppressNextSuggestionFetch {
            suppressNextSuggestionFetch = false
            return
        }
        suggestTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchSuggestions = []
            highlightedSuggestionIndex = nil
            isSuggestionsVisible = false
            return
        }

        suggestTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            let fetched = await YouTubeSearchSuggester.fetchSuggestions(for: trimmed)
            guard !Task.isCancelled, let self else { return }
            if self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
                self.searchSuggestions = fetched
                self.highlightedSuggestionIndex = nil
                self.isSuggestionsVisible = !fetched.isEmpty
            }
        }
    }

    func moveSuggestionSelection(delta: Int) {
        guard !searchSuggestions.isEmpty else { return }
        isSuggestionsVisible = true
        let count = searchSuggestions.count
        if let current = highlightedSuggestionIndex {
            let next = (current + delta + count) % count
            highlightedSuggestionIndex = next
        } else {
            highlightedSuggestionIndex = delta >= 0 ? 0 : (count - 1)
        }
    }

    func dismissSuggestions() {
        suggestTask?.cancel()
        highlightedSuggestionIndex = nil
        isSuggestionsVisible = false
    }

    func triggerSearchFocus() {
        searchFocusTrigger += 1
    }

    private func updateBackgroundPlaybackAssertion() {
        #if os(macOS)
        if isPlaying {
            if backgroundActivityToken == nil {
                backgroundActivityToken = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                    reason: "TubePad Background Media Playback"
                )
            }
        } else if let token = backgroundActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            backgroundActivityToken = nil
        }
        #endif
    }
}
