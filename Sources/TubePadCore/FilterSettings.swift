import Foundation

/// User-configurable toggles for Brave's YouTube adblock and distraction-blocking suite.
public struct FilterPreferences: Codable, Equatable, Sendable {
    /// Master toggle for Brave Default Adblock & Privacy Filters (pre-roll, mid-roll, masthead, telemetry).
    public var coreAdsEnabled: Bool
    /// Hide Shorts shelves, sidebar tab, and redirect `/shorts/` URLs to `/watch?v=`.
    public var blockShorts: Bool
    /// Hide YouTube Playables shelves and game cards.
    public var blockPlayables: Bool
    /// Hide end-screen video cards, teasers, and recommended overlay panels.
    public var blockRecommendationsAndEndScreens: Bool
    /// Automatically prefer original audio tracks over YouTube auto-dubbed tracks.
    public var blockAutoDubbedAudio: Bool
    /// Hide Members-Only videos, Premium upsells, "Open in App" banners, and cookie dialogs.
    public var blockMembersOnlyAndPopups: Bool
    /// Focus Mode: hide video thumbnails across feeds and sidebars.
    public var hideThumbnails: Bool

    public init(
        coreAdsEnabled: Bool = true,
        blockShorts: Bool = true,
        blockPlayables: Bool = true,
        blockRecommendationsAndEndScreens: Bool = true,
        blockAutoDubbedAudio: Bool = true,
        blockMembersOnlyAndPopups: Bool = true,
        hideThumbnails: Bool = false
    ) {
        self.coreAdsEnabled = coreAdsEnabled
        self.blockShorts = blockShorts
        self.blockPlayables = blockPlayables
        self.blockRecommendationsAndEndScreens = blockRecommendationsAndEndScreens
        self.blockAutoDubbedAudio = blockAutoDubbedAudio
        self.blockMembersOnlyAndPopups = blockMembersOnlyAndPopups
        self.hideThumbnails = hideThumbnails
    }
}

/// Identifies a remote Brave filter list and its local bundled fallback snapshot.
public struct FilterSourceDescriptor: Codable, Identifiable, Hashable, Sendable {
    public enum Category: String, Codable, Sendable {
        case core
        case unbreak
        case shorts
        case distracting
        case experimental
        case catalog
    }

    public let id: String
    public let name: String
    public let remoteURL: URL
    public let bundledFilename: String?
    public let category: Category

    public init(
        id: String,
        name: String,
        remoteURL: URL,
        bundledFilename: String?,
        category: Category
    ) {
        self.id = id
        self.name = name
        self.remoteURL = remoteURL
        self.bundledFilename = bundledFilename
        self.category = category
    }

    public static let braveOfficialSources: [FilterSourceDescriptor] = [
        FilterSourceDescriptor(
            id: "brave-youtube-core",
            name: "Brave Core YouTube & Adblock Snapshot",
            remoteURL: URL(string: "https://raw.githubusercontent.com/brave/adblock-lists/master/brave-specific.txt")!,
            bundledFilename: "brave-youtube-core.txt",
            category: .core
        ),
        FilterSourceDescriptor(
            id: "brave-unbreak",
            name: "Brave Unbreak Exceptions",
            remoteURL: URL(string: "https://raw.githubusercontent.com/brave/adblock-lists/master/brave-unbreak.txt")!,
            bundledFilename: nil,
            category: .unbreak
        ),
        FilterSourceDescriptor(
            id: "brave-yt-shorts",
            name: "Brave YouTube Anti-Shorts (yt-shorts.txt)",
            remoteURL: URL(string: "https://raw.githubusercontent.com/brave/adblock-lists/master/brave-lists/yt-shorts.txt")!,
            bundledFilename: "brave-yt-shorts.txt",
            category: .shorts
        ),
        FilterSourceDescriptor(
            id: "brave-yt-distracting",
            name: "Brave YouTube Distractions (yt-distracting.txt)",
            remoteURL: URL(string: "https://raw.githubusercontent.com/brave/adblock-lists/master/brave-lists/yt-distracting.txt")!,
            bundledFilename: "brave-yt-distracting.txt",
            category: .distracting
        ),
        FilterSourceDescriptor(
            id: "brave-experimental",
            name: "Brave Experimental YouTube Fixes",
            remoteURL: URL(string: "https://raw.githubusercontent.com/brave/adblock-lists/master/brave-lists/experimental.txt")!,
            bundledFilename: nil,
            category: .experimental
        ),
        FilterSourceDescriptor(
            id: "brave-list-catalog",
            name: "Brave Adblock Resources Catalog",
            remoteURL: URL(string: "https://raw.githubusercontent.com/brave/adblock-resources/master/filter_lists/list_catalog.json")!,
            bundledFilename: nil,
            category: .catalog
        )
    ]
}

/// Summary telemetry displayed in Filter Settings.
public struct FilterListStats: Codable, Equatable, Sendable {
    public var networkRuleCount: Int
    public var exceptionRuleCount: Int
    public var cosmeticSelectorCount: Int
    public var scriptletCount: Int
    public var compiledShardCount: Int
    public var lastUpdated: Date?
    public var lastUpdateSource: String
    public var lastError: String?

    public init(
        networkRuleCount: Int = 0,
        exceptionRuleCount: Int = 0,
        cosmeticSelectorCount: Int = 0,
        scriptletCount: Int = 0,
        compiledShardCount: Int = 0,
        lastUpdated: Date? = nil,
        lastUpdateSource: String = "Bundled Brave Filters",
        lastError: String? = nil
    ) {
        self.networkRuleCount = networkRuleCount
        self.exceptionRuleCount = exceptionRuleCount
        self.cosmeticSelectorCount = cosmeticSelectorCount
        self.scriptletCount = scriptletCount
        self.compiledShardCount = compiledShardCount
        self.lastUpdated = lastUpdated
        self.lastUpdateSource = lastUpdateSource
        self.lastError = lastError
    }
}
