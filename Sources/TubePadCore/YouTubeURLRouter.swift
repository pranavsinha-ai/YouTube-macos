import Foundation

/// Advanced search filter options matching YouTube's search filter query parameters.
public struct YouTubeSearchFilterOptions: Equatable, Hashable, Sendable {
    public enum UploadDate: String, CaseIterable, Identifiable, Sendable {
        case any = "Any time"
        case lastHour = "Last hour"
        case today = "Today"
        case thisWeek = "This week"
        case thisMonth = "This month"
        case thisYear = "This year"
        public var id: String { rawValue }
    }

    public enum ResultType: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case video = "Video"
        case channel = "Channel"
        case playlist = "Playlist"
        case movie = "Movie"
        public var id: String { rawValue }
    }

    public enum Duration: String, CaseIterable, Identifiable, Sendable {
        case any = "Any duration"
        case short = "Under 4 minutes"
        case medium = "4–20 minutes"
        case long = "Over 20 minutes"
        public var id: String { rawValue }
    }

    public var uploadDate: UploadDate
    public var resultType: ResultType
    public var duration: Duration
    public var is4K: Bool
    public var isHD: Bool
    public var subtitlesCC: Bool
    public var isLive: Bool
    public var isHDR: Bool

    public init(
        uploadDate: UploadDate = .any,
        resultType: ResultType = .all,
        duration: Duration = .any,
        is4K: Bool = false,
        isHD: Bool = false,
        subtitlesCC: Bool = false,
        isLive: Bool = false,
        isHDR: Bool = false
    ) {
        self.uploadDate = uploadDate
        self.resultType = resultType
        self.duration = duration
        self.is4K = is4K
        self.isHD = isHD
        self.subtitlesCC = subtitlesCC
        self.isLive = isLive
        self.isHDR = isHDR
    }

    public var isDefault: Bool {
        uploadDate == .any &&
        resultType == .all &&
        duration == .any &&
        !is4K && !isHD && !subtitlesCC && !isLive && !isHDR
    }

    /// Encodes YouTube's protobuf-backed `sp` query parameter when common filters are selected.
    public var youtubeSPParameter: String? {
        guard !isDefault else { return nil }
        // Build compact SearchFilters proto: field 2 (varint uploadDate), field 3 (varint resultType),
        // field 4 (varint duration), field 5..14 boolean feature flags wrapped in field 2 (SearchRequest).
        var filterBytes: [UInt8] = []
        if uploadDate != .any {
            let code: UInt8 = switch uploadDate {
            case .any: 0
            case .lastHour: 1
            case .today: 2
            case .thisWeek: 3
            case .thisMonth: 4
            case .thisYear: 5
            }
            filterBytes.append(contentsOf: [0x08, code])
        }
        if resultType != .all {
            let code: UInt8 = switch resultType {
            case .all: 0
            case .video: 1
            case .channel: 2
            case .playlist: 3
            case .movie: 4
            }
            filterBytes.append(contentsOf: [0x10, code])
        }
        if duration != .any {
            let code: UInt8 = switch duration {
            case .any: 0
            case .short: 1
            case .long: 2
            case .medium: 3
            }
            filterBytes.append(contentsOf: [0x18, code])
        }
        if isHD { filterBytes.append(contentsOf: [0x20, 0x01]) }
        if subtitlesCC { filterBytes.append(contentsOf: [0x28, 0x01]) }
        if isLive { filterBytes.append(contentsOf: [0x40, 0x01]) }
        if is4K { filterBytes.append(contentsOf: [0x70, 0x01]) }
        if isHDR { filterBytes.append(contentsOf: [0xC8, 0x01, 0x01]) }

        guard !filterBytes.isEmpty else { return nil }
        var envelope: [UInt8] = [0x12, UInt8(filterBytes.count)]
        envelope.append(contentsOf: filterBytes)
        return Data(envelope).base64EncodedString()
    }
}

/// Official Explore / Trending destinations.
public enum YouTubeExploreDestination: String, CaseIterable, Identifiable, Sendable {
    case trending = "Trending"
    case music = "Music"
    case gaming = "Gaming"
    case news = "News"
    case sports = "Sports"
    case podcasts = "Podcasts"
    case shopping = "Shopping"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .trending: return "flame.fill"
        case .music: return "music.note"
        case .gaming: return "gamecontroller.fill"
        case .news: return "newspaper.fill"
        case .sports: return "sportscourt.fill"
        case .podcasts: return "mic.fill"
        case .shopping: return "bag.fill"
        }
    }

    public var url: URL {
        switch self {
        case .trending: return URL(string: "https://www.youtube.com/feed/trending")!
        case .music: return URL(string: "https://www.youtube.com/channel/UC-9-kyTW8ZkZNDHQJ6FgpwQ")!
        case .gaming: return URL(string: "https://www.youtube.com/gaming")!
        case .news: return URL(string: "https://www.youtube.com/news")!
        case .sports: return URL(string: "https://www.youtube.com/sports")!
        case .podcasts: return URL(string: "https://www.youtube.com/podcasts")!
        case .shopping: return URL(string: "https://www.youtube.com/channel/UCkYQyvc_i9hXEo4xic9Hh2g")!
        }
    }
}

/// Helpers for rewriting YouTube Shorts URLs, extracting video IDs, and building search URLs.
public enum YouTubeURLRouter {
    private static let youtubeHosts: Set<String> = [
        "youtube.com",
        "www.youtube.com",
        "m.youtube.com",
        "music.youtube.com"
    ]

    /// Returns true when the URL host is a recognized YouTube domain.
    public static func isYouTubeHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return youtubeHosts.contains(host) || host.hasSuffix(".youtube.com")
    }

    /// Extracts the video ID from `/shorts/<id>` URLs if present.
    public static func extractShortsVideoID(from url: URL) -> String? {
        guard isYouTubeHost(url.host) else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count >= 2, components[0].lowercased() == "shorts" else {
            return nil
        }
        let candidate = components[1]
        guard isValidVideoID(candidate) else { return nil }
        return candidate
    }

    /// Rewrites `/shorts/<id>` URLs to standard `/watch?v=<id>` when `blockShorts` is enabled.
    public static func redirectShortsURLIfNeeded(_ url: URL, blockShorts: Bool) -> URL? {
        guard blockShorts, let videoID = extractShortsVideoID(from: url) else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube.com"
        components.path = "/watch"
        var queryItems = [URLQueryItem(name: "v", value: videoID)]
        if let existing = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            for item in existing where item.name == "t" || item.name == "list" {
                queryItems.append(item)
            }
        }
        components.queryItems = queryItems
        return components.url
    }

    /// Extracts the `v` parameter from a `/watch` URL, or falls back to Shorts ID if applicable.
    public static func extractVideoID(from url: URL) -> String? {
        guard isYouTubeHost(url.host) else { return nil }
        if url.path.lowercased().hasPrefix("/watch"),
           let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
           let v = items.first(where: { $0.name == "v" })?.value,
           isValidVideoID(v) {
            return v
        }
        return extractShortsVideoID(from: url)
    }

    /// Strips known tracking parameters (aligned with Brave's `clean-urls.json`) while keeping playback params.
    public static func cleanTrackingParameters(from url: URL) -> URL {
        guard isYouTubeHost(url.host),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems, !queryItems.isEmpty else {
            return url
        }
        let strippedNames: Set<String> = ["si", "pp", "feature", "ab_channel"]
        let filtered = queryItems.filter { !strippedNames.contains($0.name.lowercased()) }
        guard filtered.count != queryItems.count else { return url }
        components.queryItems = filtered.isEmpty ? nil : filtered
        return components.url ?? url
    }

    /// Builds a YouTube search results URL for the given query string and optional search filters.
    public static func searchURL(
        for query: String,
        filters: YouTubeSearchFilterOptions = YouTubeSearchFilterOptions()
    ) -> URL {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return URL(string: "https://www.youtube.com/")!
        }
        var components = URLComponents(string: "https://www.youtube.com/results")!
        var items = [URLQueryItem(name: "search_query", value: trimmed)]
        if let sp = filters.youtubeSPParameter {
            items.append(URLQueryItem(name: "sp", value: sp))
        }
        components.queryItems = items
        return components.url ?? URL(string: "https://www.youtube.com/")!
    }

    private static func isValidVideoID(_ id: String) -> Bool {
        guard id.count >= 6 && id.count <= 20 else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-"
        }
    }
}
