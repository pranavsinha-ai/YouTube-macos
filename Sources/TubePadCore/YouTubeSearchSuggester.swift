import Foundation

/// Fetches and parses YouTube search autocomplete suggestions.
public enum YouTubeSearchSuggester {
    /// Builds the YouTube autocomplete query URL for a user search prefix.
    public static func buildSuggestURL(for query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var components = URLComponents(string: "https://suggestqueries.google.com/complete/search")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "firefox"),
            URLQueryItem(name: "ds", value: "yt"),
            URLQueryItem(name: "q", value: trimmed)
        ]
        return components?.url
    }

    /// Parses suggestions from YouTube's autocomplete JSON payload (`["query", ["s1", "s2", ...]]`).
    public static func parseSuggestions(from data: Data, limit: Int = 8) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              root.count >= 2,
              let rawList = root[1] as? [Any] else {
            return []
        }

        var seen = Set<String>()
        var results: [String] = []
        for entry in rawList {
            let candidate: String?
            if let str = entry as? String {
                candidate = str
            } else if let arr = entry as? [Any], let first = arr.first as? String {
                candidate = first
            } else {
                candidate = nil
            }
            guard let text = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            let key = text.lowercased()
            if seen.insert(key).inserted {
                results.append(text)
                if results.count >= limit { break }
            }
        }
        return results
    }

    /// Fetches live YouTube search autocomplete suggestions asynchronously.
    public static func fetchSuggestions(
        for query: String,
        session: URLSession = .shared
    ) async -> [String] {
        guard let url = buildSuggestURL(for: query) else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                return []
            }
            return parseSuggestions(from: data)
        } catch {
            return []
        }
    }
}
