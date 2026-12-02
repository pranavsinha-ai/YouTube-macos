import Foundation

/// Parsed representation of an AdBlock Plus / Brave / EasyList network rule.
public struct AdblockNetworkRule: Equatable, Sendable {
    public let rawLine: String
    public let isException: Bool
    public let pattern: String
    public let isRegexLiteral: Bool
    public let resourceTypes: [String]
    public let loadType: String?
    public let ifDomains: [String]
    public let unlessDomains: [String]
    public let isCaseSensitive: Bool

    public init(
        rawLine: String,
        isException: Bool,
        pattern: String,
        isRegexLiteral: Bool = false,
        resourceTypes: [String] = [],
        loadType: String? = nil,
        ifDomains: [String] = [],
        unlessDomains: [String] = [],
        isCaseSensitive: Bool = false
    ) {
        self.rawLine = rawLine
        self.isException = isException
        self.pattern = pattern
        self.isRegexLiteral = isRegexLiteral
        self.resourceTypes = resourceTypes
        self.loadType = loadType
        self.ifDomains = ifDomains
        self.unlessDomains = unlessDomains
        self.isCaseSensitive = isCaseSensitive
    }
}

/// Parsed cosmetic element-hiding rule (`domain##selector` or `domain#@#selector`).
public struct AdblockCosmeticRule: Equatable, Sendable {
    public let domains: [String]
    public let excludedDomains: [String]
    public let selector: String
    public let isException: Bool

    public init(
        domains: [String],
        excludedDomains: [String],
        selector: String,
        isException: Bool
    ) {
        self.domains = domains
        self.excludedDomains = excludedDomains
        self.selector = selector
        self.isException = isException
    }

    /// Returns true if this rule applies to `host` (e.g., `www.youtube.com`).
    public func applies(toHost host: String) -> Bool {
        let lowerHost = host.lowercased()
        for excluded in excludedDomains where Self.host(lowerHost, matches: excluded) {
            return false
        }
        if domains.isEmpty {
            return true
        }
        return domains.contains { Self.host(lowerHost, matches: $0) }
    }

    private static func host(_ host: String, matches domain: String) -> Bool {
        let d = domain.lowercased()
        return host == d || host.hasSuffix("." + d)
    }
}

/// Parsed Brave/uBlock scriptlet injection rule (`domain##+js(name, arg1, ...)`).
public struct AdblockScriptletRule: Equatable, Sendable {
    public let domains: [String]
    public let excludedDomains: [String]
    public let name: String
    public let arguments: [String]

    public init(
        domains: [String],
        excludedDomains: [String],
        name: String,
        arguments: [String]
    ) {
        self.domains = domains
        self.excludedDomains = excludedDomains
        self.name = name
        self.arguments = arguments
    }

    public func applies(toHost host: String) -> Bool {
        let lowerHost = host.lowercased()
        for excluded in excludedDomains where lowerHost == excluded || lowerHost.hasSuffix("." + excluded) {
            return false
        }
        if domains.isEmpty {
            return true
        }
        return domains.contains { lowerHost == $0 || lowerHost.hasSuffix("." + $0) }
    }
}

/// Aggregate result of parsing one or more ABP/Brave filter lists.
public struct ParsedFilterSet: Equatable, Sendable {
    public var networkRules: [AdblockNetworkRule]
    public var cosmeticRules: [AdblockCosmeticRule]
    public var scriptletRules: [AdblockScriptletRule]

    public init(
        networkRules: [AdblockNetworkRule] = [],
        cosmeticRules: [AdblockCosmeticRule] = [],
        scriptletRules: [AdblockScriptletRule] = []
    ) {
        self.networkRules = networkRules
        self.cosmeticRules = cosmeticRules
        self.scriptletRules = scriptletRules
    }

    public mutating func merge(_ other: ParsedFilterSet) {
        networkRules.append(contentsOf: other.networkRules)
        cosmeticRules.append(contentsOf: other.cosmeticRules)
        scriptletRules.append(contentsOf: other.scriptletRules)
    }
}

/// High-performance AdBlock Plus / Brave filter list parser.
public enum AdblockRuleParser {
    private static let resourceTypeMap: [String: String] = [
        "script": "script",
        "image": "image",
        "stylesheet": "style-sheet",
        "css": "style-sheet",
        "xmlhttprequest": "raw",
        "xhr": "raw",
        "fetch": "raw",
        "subdocument": "document",
        "document": "document",
        "media": "media",
        "font": "font",
        "popup": "popup",
        "ping": "raw",
        "other": "raw"
    ]

    /// Parses raw filter list text into structured network, cosmetic, and scriptlet rules.
    public static func parse(_ text: String) -> ParsedFilterSet {
        var result = ParsedFilterSet()
        text.enumerateLines { rawLine, _ in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return }
            if line.hasPrefix("!") || line.hasPrefix("[") || line.hasPrefix("# ") || line == "#" {
                return
            }

            if let scriptlet = parseScriptletRule(line) {
                result.scriptletRules.append(scriptlet)
                return
            }

            if let cosmetic = parseCosmeticRule(line) {
                result.cosmeticRules.append(cosmetic)
                return
            }

            if let network = parseNetworkRule(line) {
                result.networkRules.append(network)
            }
        }
        return result
    }

    private static func parseScriptletRule(_ line: String) -> AdblockScriptletRule? {
        guard let markerRange = line.range(of: "##+js("), line.hasSuffix(")") else {
            return nil
        }
        let domainPart = String(line[..<markerRange.lowerBound])
        let innerStart = markerRange.upperBound
        let innerEnd = line.index(before: line.endIndex)
        guard innerStart <= innerEnd else { return nil }
        let body = String(line[innerStart..<innerEnd]).trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return nil }

        let tokens = splitScriptletArguments(body)
        guard let name = tokens.first, !name.isEmpty else { return nil }
        let args = Array(tokens.dropFirst())
        let (domains, excluded) = parseDomainList(domainPart)
        return AdblockScriptletRule(domains: domains, excludedDomains: excluded, name: name, arguments: args)
    }

    private static func parseCosmeticRule(_ line: String) -> AdblockCosmeticRule? {
        let separator: String
        let isException: Bool
        if let range = line.range(of: "#@#") {
            separator = "#@#"
            isException = true
            _ = range
        } else if line.contains("##") {
            separator = "##"
            isException = false
        } else {
            return nil
        }

        guard let sepRange = line.range(of: separator) else { return nil }
        let domainPart = String(line[..<sepRange.lowerBound])
        let selector = String(line[sepRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        // Skip procedural uBO-only directives that WebKit CSS doesn't parse directly (except :has)
        guard !selector.isEmpty,
              !selector.hasPrefix("+js("),
              !selector.contains(":style("),
              !selector.contains(":has-text("),
              !selector.contains(":xpath("),
              !selector.contains(":upward("),
              !selector.contains(":matches-css(") else {
            return nil
        }
        let (domains, excluded) = parseDomainList(domainPart)
        return AdblockCosmeticRule(domains: domains, excludedDomains: excluded, selector: selector, isException: isException)
    }

    private static func parseNetworkRule(_ line: String) -> AdblockNetworkRule? {
        var working = line
        var isException = false
        if working.hasPrefix("@@") {
            isException = true
            working = String(working.dropFirst(2))
        }

        // Ignore cosmetic-like lines that slipped through (#?#)
        if working.contains("#?#") || working.contains("#$#") {
            return nil
        }

        var patternPart = working
        var optionsPart: String?
        if !working.hasPrefix("/"), let dollarIdx = working.lastIndex(of: "$") {
            patternPart = String(working[..<dollarIdx])
            optionsPart = String(working[working.index(after: dollarIdx)...])
        }

        guard !patternPart.isEmpty else { return nil }

        let isRegexLiteral = patternPart.count >= 2 && patternPart.hasPrefix("/") && patternPart.hasSuffix("/")
        var resourceTypes: [String] = []
        var loadType: String?
        var ifDomains: [String] = []
        var unlessDomains: [String] = []
        var isCaseSensitive = false

        if let optionsPart, !optionsPart.isEmpty {
            let options = optionsPart.split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces).lowercased()
            }
            for opt in options {
                if opt == "badfilter" || opt.hasPrefix("redirect=") || opt.hasPrefix("removeparam=") || opt.hasPrefix("csp=") {
                    return nil
                }
                if opt == "third-party" || opt == "3p" {
                    loadType = "third-party"
                } else if opt == "~third-party" || opt == "1p" || opt == "first-party" {
                    loadType = "first-party"
                } else if opt == "match-case" {
                    isCaseSensitive = true
                } else if opt.hasPrefix("domain=") {
                    let domStr = String(opt.dropFirst("domain=".count))
                    let (inc, exc) = parseDomainList(domStr, separator: "|")
                    ifDomains.append(contentsOf: inc)
                    unlessDomains.append(contentsOf: exc)
                } else if let mapped = resourceTypeMap[opt] {
                    if !resourceTypes.contains(mapped) {
                        resourceTypes.append(mapped)
                    }
                }
            }
        }

        return AdblockNetworkRule(
            rawLine: line,
            isException: isException,
            pattern: patternPart,
            isRegexLiteral: isRegexLiteral,
            resourceTypes: resourceTypes,
            loadType: loadType,
            ifDomains: ifDomains,
            unlessDomains: unlessDomains,
            isCaseSensitive: isCaseSensitive
        )
    }

    private static func parseDomainList(_ raw: String, separator: Character = ",") -> ([String], [String]) {
        guard !raw.isEmpty else { return ([], []) }
        var included: [String] = []
        var excluded: [String] = []
        for entry in raw.split(separator: separator) {
            let trimmed = entry.trimmingCharacters(in: .whitespaces).lowercased()
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("~") {
                let dom = String(trimmed.dropFirst())
                if !dom.isEmpty { excluded.append(dom) }
            } else {
                included.append(trimmed)
            }
        }
        return (included, excluded)
    }

    private static func splitScriptletArguments(_ body: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false

        for ch in body {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" {
                escaped = true
                continue
            }
            if ch == "'" && !inDoubleQuote {
                inSingleQuote.toggle()
                continue
            }
            if ch == "\"" && !inSingleQuote {
                inDoubleQuote.toggle()
                continue
            }
            if ch == "," && !inSingleQuote && !inDoubleQuote {
                parts.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty {
            parts.append(tail)
        }
        return parts
    }
}
