import Foundation
import WebKit

/// Manages fetching, caching, compiling, and applying Brave's official adblock and YouTube annoyance lists.
@MainActor
public final class FilterListManager: ObservableObject {
    @Published public var preferences: FilterPreferences {
        didSet {
            savePreferences()
            Task { await recompileAndPushLive() }
        }
    }

    @Published public private(set) var stats: FilterListStats
    @Published public private(set) var isUpdating: Bool = false
    @Published public private(set) var compiledRuleLists: [WKContentRuleList] = []

    public private(set) var parsedFilterSet = ParsedFilterSet()
    public private(set) var currentCosmeticCSS: String = ""
    public private(set) var currentLayoutCSS: String = ""
    public private(set) var currentDocumentStartJS: String = ""

    private weak var browseWebView: WKWebView?
    private weak var playerWebView: WKWebView?
    private var additionalUserScripts: [ObjectIdentifier: [WKUserScript]] = [:]
    private var periodicUpdateTask: Task<Void, Never>?

    private let userDefaults: UserDefaults
    private let cacheDirectory: URL
    private let urlSession: URLSession

    private static let prefsKey = "dev.tubepad.filterPreferences.v1"
    private static let lastUpdateKey = "dev.tubepad.filtersLastUpdated.v1"
    private static let updateIntervalSeconds: TimeInterval = 7 * 24 * 60 * 60 // 7 days

    public init(
        userDefaults: UserDefaults = .standard,
        cacheDirectory: URL? = nil,
        urlSession: URLSession = .shared
    ) {
        self.userDefaults = userDefaults
        self.urlSession = urlSession

        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = appSupport.appendingPathComponent("TubePad/Filters", isDirectory: true)
        }

        if let data = userDefaults.data(forKey: Self.prefsKey),
           let decoded = try? JSONDecoder().decode(FilterPreferences.self, from: data) {
            self.preferences = decoded
        } else {
            self.preferences = FilterPreferences()
        }

        let storedDate = userDefaults.object(forKey: Self.lastUpdateKey) as? Date
        self.stats = FilterListStats(lastUpdated: storedDate)
    }

    deinit {
        periodicUpdateTask?.cancel()
    }

    /// Registers active browse & player `WKWebView` instances so rule lists & live DOM updates stay synchronized.
    public func registerWebViews(browse: WKWebView?, player: WKWebView?) {
        self.browseWebView = browse
        self.playerWebView = player
        applyCurrentConfiguration(to: browse)
        applyCurrentConfiguration(to: player)
    }

    /// Loads cached/bundled lists, compiles `WKContentRuleList`s, and starts the 7-day background updater.
    public func bootstrap() async {
        await loadAndCompileLocalLists()
        startAutoUpdateScheduler()

        let shouldUpdateNow: Bool
        if let last = stats.lastUpdated {
            shouldUpdateNow = Date().timeIntervalSince(last) >= Self.updateIntervalSeconds
        } else {
            shouldUpdateNow = true
        }
        if shouldUpdateNow {
            Task { [weak self] in
                await self?.checkForUpdates(force: false)
            }
        }
    }

    /// Downloads fresh Brave filter lists from `brave/adblock-lists` and `brave/adblock-resources`.
    public func checkForUpdates(force: Bool = true) async {
        guard !isUpdating else { return }
        if !force, let last = stats.lastUpdated,
           Date().timeIntervalSince(last) < Self.updateIntervalSeconds {
            return
        }

        isUpdating = true
        defer { isUpdating = false }

        do {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            var downloadedCount = 0

            for source in FilterSourceDescriptor.braveOfficialSources {
                var request = URLRequest(url: source.remoteURL)
                request.timeoutInterval = 20
                request.cachePolicy = .reloadIgnoringLocalCacheData

                do {
                    let (data, response) = try await urlSession.data(for: request)
                    guard let http = response as? HTTPURLResponse,
                          (200..<300).contains(http.statusCode),
                          !data.isEmpty else {
                        continue
                    }
                    let destination = cachedFileURL(for: source)
                    try data.write(to: destination, options: .atomic)
                    downloadedCount += 1
                } catch {
                    // Continue other sources if one fails offline
                    continue
                }
            }

            if downloadedCount > 0 {
                let now = Date()
                userDefaults.set(now, forKey: Self.lastUpdateKey)
                stats.lastUpdated = now
                stats.lastUpdateSource = "Brave GitHub (\(downloadedCount) lists)"
                stats.lastError = nil
                await loadAndCompileLocalLists()
            } else {
                stats.lastError = "Offline or GitHub unreachable; using cached/bundled Brave rules."
            }
        } catch {
            stats.lastError = error.localizedDescription
        }
    }

    /// Rebuilds cosmetic CSS, scriptlets, and WebKit content rules from active preferences.
    public func loadAndCompileLocalLists() async {
        var combined = ParsedFilterSet()

        for source in FilterSourceDescriptor.braveOfficialSources where source.category != .catalog {
            guard isSourceEnabled(source) else { continue }
            if let text = loadText(for: source) {
                let parsed = AdblockRuleParser.parse(text)
                combined.merge(parsed)
            }
        }

        self.parsedFilterSet = combined
        await compileRulesAndRebuildScripts()
    }

    /// Recompiles scripts & content rule lists on toggle change and pushes live DOM updates immediately.
    public func recompileAndPushLive() async {
        await loadAndCompileLocalLists()
        pushLiveDOMUpdate(to: browseWebView)
        pushLiveDOMUpdate(to: playerWebView)
    }

    /// Registers an extra per-WebView user script so Brave Shield scriptlet updates preserve it.
    public func registerAdditionalUserScript(_ script: WKUserScript, for webView: WKWebView) {
        let key = ObjectIdentifier(webView)
        var list = additionalUserScripts[key] ?? []
        list.append(script)
        additionalUserScripts[key] = list
        webView.configuration.userContentController.addUserScript(script)
    }

    public func applyCurrentConfiguration(to webView: WKWebView?) {
        guard let webView else { return }
        let controller = webView.configuration.userContentController

        controller.removeAllContentRuleLists()
        for ruleList in compiledRuleLists {
            controller.add(ruleList)
        }

        controller.removeAllUserScripts()
        if !currentDocumentStartJS.isEmpty {
            let script = WKUserScript(
                source: currentDocumentStartJS,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false,
                in: .page
            )
            controller.addUserScript(script)
        }
        for extra in additionalUserScripts[ObjectIdentifier(webView)] ?? [] {
            controller.addUserScript(extra)
        }
    }

    public func pushLiveDOMUpdate(to webView: WKWebView?) {
        guard let webView else { return }
        let js = ScriptletBuilder.buildLiveUpdateCall(
            preferences: preferences,
            cosmeticCSS: currentCosmeticCSS,
            iPadLayoutCSS: currentLayoutCSS
        )
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - Private Helpers

    private func compileRulesAndRebuildScripts() async {
        let cosmeticCSS = CosmeticCSSBuilder.buildCosmeticCSS(
            preferences: preferences,
            parsedCosmeticRules: parsedFilterSet.cosmeticRules
        )
        let layoutCSS = CosmeticCSSBuilder.buildIPadLayoutCSS(hideWebSidebarChrome: true)
        let docStartJS = ScriptletBuilder.buildDocumentStartScript(
            preferences: preferences,
            cosmeticCSS: cosmeticCSS,
            iPadLayoutCSS: layoutCSS,
            extraScriptlets: preferences.coreAdsEnabled ? parsedFilterSet.scriptletRules : []
        )

        self.currentCosmeticCSS = cosmeticCSS
        self.currentLayoutCSS = layoutCSS
        self.currentDocumentStartJS = docStartJS

        let networkRules = preferences.coreAdsEnabled ? parsedFilterSet.networkRules : []
        let shards = ContentRuleListCompiler.compileToJSONShards(rules: networkRules)
        var (compiled, errors) = await ContentRuleListCompiler.compileInStore(shards: shards)
        if compiled.isEmpty && !shards.isEmpty {
            let localStoreURL = cacheDirectory.appendingPathComponent("WebKitRuleStore", isDirectory: true)
            let localStore = WKContentRuleListStore(url: localStoreURL)
            let fallbackResult = await ContentRuleListCompiler.compileInStore(shards: shards, store: localStore)
            compiled = fallbackResult.0
            errors = fallbackResult.1
        }
        self.compiledRuleLists = compiled

        stats.networkRuleCount = networkRules.filter { !$0.isException }.count
        stats.exceptionRuleCount = networkRules.filter(\.isException).count
        stats.cosmeticSelectorCount = parsedFilterSet.cosmeticRules.count
        stats.scriptletCount = parsedFilterSet.scriptletRules.count
        stats.compiledShardCount = compiled.count
        if !errors.isEmpty {
            stats.lastError = errors.joined(separator: "; ")
        }

        applyCurrentConfiguration(to: browseWebView)
        applyCurrentConfiguration(to: playerWebView)
    }

    private func startAutoUpdateScheduler() {
        periodicUpdateTask?.cancel()
        periodicUpdateTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.updateIntervalSeconds * 1_000_000_000))
                guard !Task.isCancelled else { break }
                await self?.checkForUpdates(force: true)
            }
        }
    }

    private func isSourceEnabled(_ source: FilterSourceDescriptor) -> Bool {
        switch source.category {
        case .core, .unbreak, .experimental:
            return preferences.coreAdsEnabled
        case .shorts:
            return preferences.blockShorts
        case .distracting:
            return preferences.blockPlayables ||
                preferences.blockRecommendationsAndEndScreens ||
                preferences.blockMembersOnlyAndPopups
        case .catalog:
            return false
        }
    }

    private func loadText(for source: FilterSourceDescriptor) -> String? {
        let cachedURL = cachedFileURL(for: source)
        if let text = try? String(contentsOf: cachedURL, encoding: .utf8), !text.isEmpty {
            return text
        }
        guard let bundled = source.bundledFilename else { return nil }
        let name = (bundled as NSString).deletingPathExtension
        let ext = (bundled as NSString).pathExtension
        if let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Filters") {
            return try? String(contentsOf: url, encoding: .utf8)
        }
        return nil
    }

    private func cachedFileURL(for source: FilterSourceDescriptor) -> URL {
        cacheDirectory.appendingPathComponent("\(source.id).txt")
    }

    private func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) {
            userDefaults.set(data, forKey: Self.prefsKey)
        }
    }
}
