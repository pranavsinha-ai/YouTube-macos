import Foundation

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

    /// Builds a YouTube search results URL for the given query string.
    public static func searchURL(for query: String) -> URL {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return URL(string: "https://www.youtube.com/")!
        }
        var components = URLComponents(string: "https://www.youtube.com/results")!
        components.queryItems = [URLQueryItem(name: "search_query", value: trimmed)]
        return components.url ?? URL(string: "https://www.youtube.com/")!
    }

    private static func isValidVideoID(_ id: String) -> Bool {
        guard id.count >= 6 && id.count <= 20 else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-"
        }
    }
}
