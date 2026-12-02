import Foundation
import WebKit

/// Compiles `AdblockNetworkRule` items into WebKit `WKContentRuleList` JSON shards.
public enum ContentRuleListCompiler {
    /// WebKit content blocker rule entry.
    struct WebKitRule: Encodable {
        struct Trigger: Encodable {
            let urlFilter: String
            let urlFilterIsCaseSensitive: Bool?
            let loadType: [String]?
            let resourceType: [String]?
            let ifDomain: [String]?
            let unlessDomain: [String]?

            enum CodingKeys: String, CodingKey {
                case urlFilter = "url-filter"
                case urlFilterIsCaseSensitive = "url-filter-is-case-sensitive"
                case loadType = "load-type"
                case resourceType = "resource-type"
                case ifDomain = "if-domain"
                case unlessDomain = "unless-domain"
            }
        }

        struct Action: Encodable {
            let type: String
        }

        let trigger: Trigger
        let action: Action
    }

    /// Converts parsed network rules into JSON shards ready for `WKContentRuleListStore`.
    /// Blocking rules precede exception (`ignore-previous-rules`) rules so WebKit honors exceptions.
    public static func compileToJSONShards(
        rules: [AdblockNetworkRule],
        maxRulesPerShard: Int = 45_000
    ) -> [String] {
        var blockingEntries: [WebKitRule] = []
        var exceptionEntries: [WebKitRule] = []

        var seenKeys = Set<String>()
        for rule in rules {
            guard let compiled = convertRule(rule) else { continue }
            for entry in compiled {
                let dedupKey = "\(entry.action.type)|\(entry.trigger.urlFilter)|\(entry.trigger.loadType?.joined() ?? "")|\(entry.trigger.resourceType?.joined() ?? "")"
                guard seenKeys.insert(dedupKey).inserted else { continue }
                if rule.isException {
                    exceptionEntries.append(entry)
                } else {
                    blockingEntries.append(entry)
                }
            }
        }

        let ordered = blockingEntries + exceptionEntries
        guard !ordered.isEmpty else { return [] }

        let encoder = JSONEncoder()
        var shards: [String] = []
        var index = 0
        while index < ordered.count {
            let end = min(index + maxRulesPerShard, ordered.count)
            let slice = Array(ordered[index..<end])
            if let data = try? encoder.encode(slice),
               let json = String(data: data, encoding: .utf8) {
                shards.append(json)
            }
            index = end
        }
        return shards
    }

    /// Compiles JSON shards into `WKContentRuleList` instances using `WKContentRuleListStore`.
    @MainActor
    public static func compileInStore(
        shards: [String],
        identifierPrefix: String = "tubepad-brave",
        store: WKContentRuleListStore? = nil
    ) async -> ([WKContentRuleList], [String]) {
        guard let resolvedStore = store ?? WKContentRuleListStore.default() else {
            return ([], ["WKContentRuleListStore.default() unavailable"])
        }
        var compiledLists: [WKContentRuleList] = []
        var errors: [String] = []

        for (idx, shardJSON) in shards.enumerated() {
            let identifier = "\(identifierPrefix)-\(idx)"
            do {
                let ruleList = try await compileSingle(
                    identifier: identifier,
                    encodedJSON: shardJSON,
                    store: resolvedStore
                )
                compiledLists.append(ruleList)
            } catch {
                errors.append("Shard \(idx): \(error.localizedDescription)")
            }
        }

        // Remove stale shards if list shrunk
        let existingIDs = await availableIdentifiers(in: resolvedStore)
        for oldID in existingIDs where oldID.hasPrefix("\(identifierPrefix)-") {
            let suffix = String(oldID.dropFirst("\(identifierPrefix)-".count))
            if let num = Int(suffix), num >= shards.count {
                try? await removeRuleList(identifier: oldID, store: resolvedStore)
            }
        }

        return (compiledLists, errors)
    }

    @MainActor
    private static func compileSingle(
        identifier: String,
        encodedJSON: String,
        store: WKContentRuleListStore
    ) async throws -> WKContentRuleList {
        try await withCheckedThrowingContinuation { continuation in
            store.compileContentRuleList(
                forIdentifier: identifier,
                encodedContentRuleList: encodedJSON
            ) { ruleList, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let ruleList {
                    continuation.resume(returning: ruleList)
                } else {
                    continuation.resume(throwing: NSError(
                        domain: "TubePad.ContentRuleList",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "Unknown compilation failure"]
                    ))
                }
            }
        }
    }

    @MainActor
    private static func availableIdentifiers(in store: WKContentRuleListStore) async -> [String] {
        await withCheckedContinuation { continuation in
            store.getAvailableContentRuleListIdentifiers { ids in
                continuation.resume(returning: ids ?? [])
            }
        }
    }

    @MainActor
    private static func removeRuleList(identifier: String, store: WKContentRuleListStore) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            store.removeContentRuleList(forIdentifier: identifier) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    // MARK: - Pattern Translation

    static func convertRule(_ rule: AdblockNetworkRule) -> [WebKitRule]? {
        let filters = translatePatternToWebKitFilters(rule.pattern, isRegexLiteral: rule.isRegexLiteral)
        guard !filters.isEmpty else { return nil }

        let actionType = rule.isException ? "ignore-previous-rules" : "block"
        let ifDomains = normalizeWebKitDomains(rule.ifDomains)
        let unlessDomains = ifDomains == nil ? normalizeWebKitDomains(rule.unlessDomains) : nil

        return filters.compactMap { filter in
            guard isValidWebKitRegex(filter) else { return nil }
            let trigger = WebKitRule.Trigger(
                urlFilter: filter,
                urlFilterIsCaseSensitive: rule.isCaseSensitive ? true : nil,
                loadType: rule.loadType.map { [$0] },
                resourceType: rule.resourceTypes.isEmpty ? nil : rule.resourceTypes,
                ifDomain: ifDomains,
                unlessDomain: unlessDomains
            )
            return WebKitRule(trigger: trigger, action: WebKitRule.Action(type: actionType))
        }
    }

    static func translatePatternToWebKitFilters(_ pattern: String, isRegexLiteral: Bool) -> [String] {
        guard pattern.canBeConverted(to: .ascii) else { return [] }

        if isRegexLiteral {
            let inner = String(pattern.dropFirst().dropLast())
            return isValidWebKitRegex(inner) ? [inner] : []
        }

        var working = pattern
        var anchorStart = false
        var domainAnchor = false
        var anchorEnd = false

        if working.hasPrefix("||") {
            domainAnchor = true
            working = String(working.dropFirst(2))
        } else if working.hasPrefix("|") {
            anchorStart = true
            working = String(working.dropFirst(1))
        }

        if working.hasSuffix("|") {
            anchorEnd = true
            working = String(working.dropLast(1))
        }

        guard !working.isEmpty else { return [] }

        // Split on trailing `^` separator for clean WebKit domain/path regex without `|` alternation
        let endsWithSeparator = working.hasSuffix("^")
        if endsWithSeparator {
            working = String(working.dropLast())
        }

        let escapedBody = escapeABPPatternBody(working)
        guard !escapedBody.isEmpty else { return [] }

        var prefix = ""
        if domainAnchor {
            prefix = "^https?://([^:/]+\\.)?"
        } else if anchorStart {
            prefix = "^"
        }

        if endsWithSeparator {
            let withSep = prefix + escapedBody + "[:/?#]"
            let atEnd = prefix + escapedBody + "$"
            return [withSep, atEnd]
        }

        let suffix = anchorEnd ? "$" : ""
        return [prefix + escapedBody + suffix]
    }

    private static func escapeABPPatternBody(_ body: String) -> String {
        var result = ""
        for ch in body {
            switch ch {
            case "*":
                result.append(".*")
            case "^":
                result.append("[:/?#]")
            case ".", "+", "?", "(", ")", "[", "]", "{", "}", "\\", "$":
                result.append("\\")
                result.append(ch)
            default:
                result.append(ch)
            }
        }
        return result
    }

    private static func normalizeWebKitDomains(_ domains: [String]) -> [String]? {
        let normalized = domains
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && $0.canBeConverted(to: .ascii) }
            .map { $0.hasPrefix("*") ? $0 : "*\($0)" }
        return normalized.isEmpty ? nil : normalized
    }

    /// Ensures the regex uses only WebKit Content Blocker's supported ASCII subset.
    static func isValidWebKitRegex(_ regex: String) -> Bool {
        guard !regex.isEmpty,
              regex.count <= 512,
              regex.canBeConverted(to: .ascii) else {
            return false
        }
        // WebKit Content Blocker rejects alternation `|`, lookarounds `(?`, lazy quantifiers, and backrefs
        if regex.contains("|") || regex.contains("(?") || regex.contains("*?") || regex.contains("+?") {
            return false
        }
        return (try? NSRegularExpression(pattern: regex, options: [])) != nil
    }
}
