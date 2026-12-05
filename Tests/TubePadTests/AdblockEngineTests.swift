import JavaScriptCore
import WebKit
import XCTest
@testable import TubePadCore

final class AdblockEngineTests: XCTestCase {
    func testParsesNetworkExceptionCosmeticAndScriptletRules() {
        let sample = """
        ! Comment line
        [Adblock Plus 2.0]
        ||doubleclick.net^
        ||youtube.com/api/stats/ads$xmlhttprequest,domain=youtube.com|~music.youtube.com
        @@||youtube.com/api/stats/playback$xmlhttprequest
        youtube.com##ytd-ad-slot-renderer
        youtube.com#@#ytd-ad-slot-renderer
        youtube.com##+js(json-prune, adPlacements playerAds adSlots)
        youtube.com##+js(set-constant, ytInitialPlayerResponse.adPlacements, undefined)
        """

        let parsed = AdblockRuleParser.parse(sample)
        XCTAssertEqual(parsed.networkRules.count, 3)
        XCTAssertFalse(parsed.networkRules[0].isException)
        XCTAssertEqual(parsed.networkRules[1].resourceTypes, ["raw"])
        XCTAssertEqual(parsed.networkRules[1].ifDomains, ["youtube.com"])
        XCTAssertEqual(parsed.networkRules[1].unlessDomains, ["music.youtube.com"])
        XCTAssertTrue(parsed.networkRules[2].isException)

        XCTAssertEqual(parsed.cosmeticRules.count, 2)
        XCTAssertFalse(parsed.cosmeticRules[0].isException)
        XCTAssertTrue(parsed.cosmeticRules[1].isException)
        XCTAssertTrue(parsed.cosmeticRules[0].applies(toHost: "www.youtube.com"))

        XCTAssertEqual(parsed.scriptletRules.count, 2)
        XCTAssertEqual(parsed.scriptletRules[0].name, "json-prune")
        XCTAssertEqual(parsed.scriptletRules[0].arguments, ["adPlacements playerAds adSlots"])
        XCTAssertEqual(parsed.scriptletRules[1].name, "set-constant")
        XCTAssertEqual(parsed.scriptletRules[1].arguments, ["ytInitialPlayerResponse.adPlacements", "undefined"])
    }

    @MainActor
    func testCompilesBundledBraveCoreRulesInWebKitStore() async throws {
        guard let url = Bundle.module.url(forResource: "brave-youtube-core", withExtension: "txt", subdirectory: "Filters") else {
            XCTFail("Missing bundled brave-youtube-core.txt")
            return
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        let parsed = AdblockRuleParser.parse(text)
        XCTAssertGreaterThan(parsed.networkRules.count, 10)
        XCTAssertGreaterThan(parsed.cosmeticRules.count, 10)
        XCTAssertGreaterThan(parsed.scriptletRules.count, 4)

        let shards = ContentRuleListCompiler.compileToJSONShards(rules: parsed.networkRules)
        XCTAssertEqual(shards.count, 1)

        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("tubepad-test-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: storeURL) }
        let store = WKContentRuleListStore(url: storeURL)
        let (compiled, errors) = await ContentRuleListCompiler.compileInStore(
            shards: shards,
            identifierPrefix: "tubepad-test-core",
            store: store
        )
        XCTAssertTrue(errors.isEmpty, "Unexpected WebKit compile errors: \(errors)")
        XCTAssertEqual(compiled.count, 1)
    }

    func testShortsURLRedirectAndTrackingClean() {
        let shortsURL = URL(string: "https://www.youtube.com/shorts/dQw4w9WgXcQ?t=12")!
        let redirected = YouTubeURLRouter.redirectShortsURLIfNeeded(shortsURL, blockShorts: true)
        XCTAssertEqual(redirected?.absoluteString, "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=12")

        XCTAssertNil(YouTubeURLRouter.redirectShortsURLIfNeeded(shortsURL, blockShorts: false))

        let dirty = URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abcdef123&pp=ygU%3D&t=30")!
        let cleaned = YouTubeURLRouter.cleanTrackingParameters(from: dirty)
        XCTAssertEqual(cleaned.absoluteString, "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=30")
    }

    func testYouTubeSearchSuggesterParsesAutocompleteResponse() throws {
        let url = try XCTUnwrap(YouTubeSearchSuggester.buildSuggestURL(for: "swiftui tutorial"))
        XCTAssertTrue(url.absoluteString.contains("suggestqueries.google.com/complete/search"))
        XCTAssertTrue(url.absoluteString.contains("ds=yt"))

        let payload = """
        ["swiftui",["swiftui tutorial","swiftui","swiftui tutorial","swiftui animation","swiftui projects"],[]]
        """.data(using: .utf8)!
        let parsed = YouTubeSearchSuggester.parseSuggestions(from: payload)
        XCTAssertEqual(parsed, ["swiftui tutorial", "swiftui", "swiftui animation", "swiftui projects"])
        XCTAssertNil(YouTubeSearchSuggester.buildSuggestURL(for: "   "))
    }

    func testCosmeticCSSRespectsIndividualToggles() {
        var prefs = FilterPreferences(
            coreAdsEnabled: true,
            blockShorts: false,
            blockPlayables: false,
            blockRecommendationsAndEndScreens: false,
            blockAutoDubbedAudio: false,
            blockMembersOnlyAndPopups: false,
            hideThumbnails: false
        )
        let cssNoShorts = CosmeticCSSBuilder.buildCosmeticCSS(preferences: prefs)
        XCTAssertTrue(cssNoShorts.contains("ytd-ad-slot-renderer"))
        XCTAssertFalse(cssNoShorts.contains("ytd-reel-shelf-renderer"))
        XCTAssertFalse(cssNoShorts.contains("ytp-endscreen-content"))

        prefs.blockShorts = true
        prefs.blockRecommendationsAndEndScreens = true
        prefs.hideThumbnails = true
        let cssEnabled = CosmeticCSSBuilder.buildCosmeticCSS(preferences: prefs)
        XCTAssertTrue(cssEnabled.contains("ytd-reel-shelf-renderer"))
        XCTAssertTrue(cssEnabled.contains("ytp-endscreen-content"))
        XCTAssertTrue(cssEnabled.contains("ytimg.com"))
    }

    func testScriptletRuntimePrunesAdsAndUpdatesCosmeticStyleLive() throws {
        let context = try XCTUnwrap(JSContext())
        var jsErrors: [String] = []
        context.exceptionHandler = { _, exception in
            if let text = exception?.toString() {
                jsErrors.append(text)
            }
        }

        // Minimal browser globals for .atDocumentStart scriptlet verification
        context.evaluateScript("""
        var window = this;
        var addEventListener = function() {};
        var elements = {};
        var headChildren = [];
        var document = {
            head: {
                appendChild: function(el) { headChildren.push(el); if (el.id) elements[el.id] = el; }
            },
            documentElement: null,
            getElementById: function(id) { return elements[id] || null; },
            createElement: function(tag) { return { tagName: tag, id: '', textContent: '' }; },
            addEventListener: function() {},
            querySelector: function() { return null; },
            querySelectorAll: function() { return []; }
        };
        document.documentElement = document.head;
        var history = { pushState: function() {}, replaceState: function() {} };
        var location = { href: 'https://www.youtube.com/watch?v=abc12345', origin: 'https://www.youtube.com', replace: function(u) { this.href = u; } };
        var Response = function() {};
        Response.prototype.json = function() { return Promise.resolve({}); };
        var setInterval = function() { return 1; };
        var setTimeout = function() { return 1; };
        """)

        let prefs = FilterPreferences()
        let cosmetic = CosmeticCSSBuilder.buildCosmeticCSS(preferences: prefs)
        let layout = CosmeticCSSBuilder.buildIPadLayoutCSS()
        let script = ScriptletBuilder.buildDocumentStartScript(
            preferences: prefs,
            cosmeticCSS: cosmetic,
            iPadLayoutCSS: layout,
            extraScriptlets: [
                AdblockScriptletRule(domains: ["youtube.com"], excludedDomains: [], name: "json-prune", arguments: ["adPlacements playerAds adSlots"])
            ]
        )

        context.evaluateScript(script)
        XCTAssertTrue(jsErrors.isEmpty, "JS errors during scriptlet init: \(jsErrors)")

        // Assign ytInitialPlayerResponse with ad fields and verify pre-init stripping
        context.evaluateScript("""
        window.ytInitialPlayerResponse = {
            videoDetails: { videoId: 'dQw4w9WgXcQ', title: 'Test Video' },
            adPlacements: [{ ad: 1 }],
            playerAds: [{ ad: 2 }],
            adSlots: [{ slot: 3 }]
        };
        var parsedPayload = JSON.parse('{"videoDetails":{"id":"1"},"adPlacements":[1],"playerAds":[2],"adSlots":[3]}');
        """)

        let hasAdsOnInitial = context.evaluateScript(
            "Boolean('adPlacements' in window.ytInitialPlayerResponse || 'playerAds' in window.ytInitialPlayerResponse || 'adSlots' in window.ytInitialPlayerResponse)"
        ).toBool()
        let hasAdsOnParsed = context.evaluateScript(
            "Boolean('adPlacements' in parsedPayload || 'playerAds' in parsedPayload || 'adSlots' in parsedPayload)"
        ).toBool()
        let videoTitle = context.evaluateScript("window.ytInitialPlayerResponse.videoDetails.title").toString()

        XCTAssertFalse(hasAdsOnInitial)
        XCTAssertFalse(hasAdsOnParsed)
        XCTAssertEqual(videoTitle, "Test Video")

        // Verify Shorts & Endscreen selectors exist in injected <style id="tubepad-cosmetic-filters">
        let initialStyle = context.evaluateScript("document.getElementById('tubepad-cosmetic-filters').textContent").toString() ?? ""
        XCTAssertTrue(initialStyle.contains("ytd-reel-shelf-renderer"))
        XCTAssertTrue(initialStyle.contains("ytp-endscreen-content"))

        // Toggle Shorts & Endscreens OFF and push live update via __tubepadUpdateState
        var updatedPrefs = prefs
        updatedPrefs.blockShorts = false
        updatedPrefs.blockRecommendationsAndEndScreens = false
        let updatedCosmetic = CosmeticCSSBuilder.buildCosmeticCSS(preferences: updatedPrefs)
        let liveCall = ScriptletBuilder.buildLiveUpdateCall(
            preferences: updatedPrefs,
            cosmeticCSS: updatedCosmetic,
            iPadLayoutCSS: layout
        )
        context.evaluateScript(liveCall)

        let updatedStyle = context.evaluateScript("document.getElementById('tubepad-cosmetic-filters').textContent").toString() ?? ""
        XCTAssertFalse(updatedStyle.contains("ytd-reel-shelf-renderer"))
        XCTAssertFalse(updatedStyle.contains("ytp-endscreen-content"))
        XCTAssertTrue(jsErrors.isEmpty, "Unexpected JS errors: \(jsErrors)")

        // Verify playback preservation guard & explicit user pause
        let hasPreserveHelper = context.evaluateScript("typeof window.__tubepadPreservePlayback === 'function'").toBool()
        XCTAssertTrue(hasPreserveHelper)
        context.evaluateScript("window.__tubepadPreservePlayback(2000);")
        let keepUntilActive = context.evaluateScript("window.__tubepadKeepPlayingUntil > Date.now()").toBool()
        XCTAssertTrue(keepUntilActive)
        context.evaluateScript("window.__tubepadPlayerControl('pause');")
        let keepUntilCleared = context.evaluateScript("window.__tubepadKeepPlayingUntil === 0").toBool()
        XCTAssertTrue(keepUntilCleared)
    }

    @MainActor
    func testFilterListManagerLoadsBundledListsAndUpdatesStats() async throws {
        let suiteName = "dev.tubepad.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempCache = FileManager.default.temporaryDirectory
            .appendingPathComponent("tubepad-test-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempCache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempCache) }

        let manager = FilterListManager(userDefaults: defaults, cacheDirectory: tempCache)
        await manager.loadAndCompileLocalLists()

        XCTAssertGreaterThan(manager.stats.networkRuleCount, 10)
        XCTAssertGreaterThan(manager.stats.cosmeticSelectorCount, 20)
        XCTAssertGreaterThan(manager.stats.scriptletCount, 4)
        XCTAssertGreaterThanOrEqual(manager.stats.compiledShardCount, 1)
        XCTAssertTrue(manager.currentCosmeticCSS.contains("ytd-reel-shelf-renderer"))

        manager.preferences.blockShorts = false
        await manager.recompileAndPushLive()
        XCTAssertFalse(manager.currentCosmeticCSS.contains("ytd-reel-shelf-renderer"))
    }

    @MainActor
    func testLiveYouTubeWKWebViewIntegrationWhenEnabled() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["TUBEPAD_LIVE_YT_TEST"] == "1",
            "Set TUBEPAD_LIVE_YT_TEST=1 to run live YouTube WKWebView integration test"
        )

        let suiteName = "dev.tubepad.live.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempCache = FileManager.default.temporaryDirectory
            .appendingPathComponent("tubepad-live-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempCache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempCache) }

        let manager = FilterListManager(userDefaults: defaults, cacheDirectory: tempCache)
        await manager.loadAndCompileLocalLists()

        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        webView.customUserAgent = TubePadCoreInfo.iPadSafariUserAgent
        manager.registerWebViews(browse: webView, player: nil)

        let delegate = LiveTestNavDelegate()
        webView.navigationDelegate = delegate
        webView.load(URLRequest(url: URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!))
        try await delegate.waitForFinish()
        try await Task.sleep(nanoseconds: 2_500_000_000)

        // 1. Verify iPad layout & cosmetic styles injected on live YouTube DOM
        let hasStyles = try await webView.evaluateJavaScript(
            "Boolean(document.getElementById('tubepad-cosmetic-filters') && document.getElementById('tubepad-ipad-layout'))"
        ) as? Bool
        XCTAssertEqual(hasStyles, true)

        // 2. Verify ytInitialPlayerResponse has no unpruned ad keys and player has no video error
        let adKeysPresent = try await webView.evaluateJavaScript(
            "Boolean(window.ytInitialPlayerResponse && ('adPlacements' in window.ytInitialPlayerResponse || 'playerAds' in window.ytInitialPlayerResponse || 'adSlots' in window.ytInitialPlayerResponse))"
        ) as? Bool
        XCTAssertEqual(adKeysPresent, false)

        let hasPlayerError = try await webView.evaluateJavaScript(
            "Boolean(document.querySelector('#movie_player.ytp-error, .ytp-error-content'))"
        ) as? Bool
        XCTAssertEqual(hasPlayerError, false)

        let unmuteOverlayVisible = try await webView.evaluateJavaScript(
            "Array.from(document.querySelectorAll('button.ytp-unmute, .ytp-unmute')).some(el => getComputedStyle(el).display !== 'none')"
        ) as? Bool
        XCTAssertEqual(unmuteOverlayVisible, false, "Expected Tap to Unmute overlay to be hidden")

        let playerTop = try await webView.evaluateJavaScript(
            "Math.round((document.querySelector('#player-container-id, .player-container') || document.body).getBoundingClientRect().top)"
        ) as? Int
        XCTAssertEqual(playerTop, 0, "Expected video container to start at top=0 with no top black bar")

        let noOverlapAndMatchedBorders = try await webView.evaluateJavaScript("""
        (() => {
            const pc = document.querySelector('#player-container-id, .player-container');
            const mp = document.querySelector('#movie_player');
            const cm = document.querySelector('ytm-single-column-watch-next-results-renderer > ytm-item-section-renderer');
            const rel = document.querySelector('.related-items-container');
            if (!pc || !mp || !cm || !rel) return true;
            const pcR = pc.getBoundingClientRect();
            const relR = rel.getBoundingClientRect();
            const borderMatch = getComputedStyle(mp).borderColor === getComputedStyle(cm).borderColor;
            const nonOverlapping = relR.left >= pcR.right - 1 || relR.top >= pcR.bottom - 1;
            return borderMatch && nonOverlapping;
        })()
        """) as? Bool
        XCTAssertEqual(noOverlapAndMatchedBorders, true, "Expected matching video/comment border color and non-overlapping suggested panel")

        let hasInstantSwitcher = try await webView.evaluateJavaScript(
            "typeof window.__tubepadPlayVideoID === 'function' && typeof window.__tubepadPlayNextVideo === 'function'"
        ) as? Bool
        XCTAssertEqual(hasInstantSwitcher, true)

        // 3. Verify toggling Block Shorts and Block End-Screen Cards immediately updates live DOM styles
        let initialContainsShorts = try await webView.evaluateJavaScript(
            "document.getElementById('tubepad-cosmetic-filters').textContent.includes('ytd-reel-shelf-renderer')"
        ) as? Bool
        let initialContainsEndscreen = try await webView.evaluateJavaScript(
            "document.getElementById('tubepad-cosmetic-filters').textContent.includes('ytp-endscreen-content')"
        ) as? Bool
        XCTAssertEqual(initialContainsShorts, true)
        XCTAssertEqual(initialContainsEndscreen, true)

        manager.preferences.blockShorts = false
        manager.preferences.blockRecommendationsAndEndScreens = false
        await manager.recompileAndPushLive()

        let updatedContainsShorts = try await webView.evaluateJavaScript(
            "document.getElementById('tubepad-cosmetic-filters').textContent.includes('ytd-reel-shelf-renderer')"
        ) as? Bool
        let updatedContainsEndscreen = try await webView.evaluateJavaScript(
            "document.getElementById('tubepad-cosmetic-filters').textContent.includes('ytp-endscreen-content')"
        ) as? Bool
        XCTAssertEqual(updatedContainsShorts, false)
        XCTAssertEqual(updatedContainsEndscreen, false)

        // 4. Verify YouTube search results load cleanly (no infinite spinner / blocked hydration)
        manager.preferences.blockShorts = true
        await manager.recompileAndPushLive()

        webView.load(URLRequest(url: YouTubeURLRouter.searchURL(for: "swiftui")))
        try await delegate.waitForFinish()
        try await Task.sleep(nanoseconds: 2_500_000_000)

        let searchVideoCount = try await webView.evaluateJavaScript(
            "document.querySelectorAll('ytd-video-renderer, ytm-video-with-context-renderer').length"
        ) as? Int ?? 0
        XCTAssertGreaterThan(searchVideoCount, 0, "Expected search results to render video items without infinite loading")

        let searchIsGrid = try await webView.evaluateJavaScript("""
        (() => {
            const list = document.querySelector('ytm-search ytm-section-list-renderer > lazy-list, ytd-search ytd-section-list-renderer > #contents');
            const card = document.querySelector('ytm-search ytm-video-with-context-renderer, ytd-search ytd-video-renderer');
            if (!list || !card) return false;
            const cols = getComputedStyle(list).gridTemplateColumns.split(' ').length;
            return getComputedStyle(list).display === 'grid' && cols >= 3 && card.getBoundingClientRect().width < 430;
        })()
        """) as? Bool
        XCTAssertEqual(searchIsGrid, true, "Expected search results to render in multi-column tiles")

        let browsePlayerBarVisible = try await webView.evaluateJavaScript(
            "Array.from(document.querySelectorAll('#player-container-id, #player-cinematics-container')).some(el => getComputedStyle(el).display !== 'none' && el.getBoundingClientRect().height > 0)"
        ) as? Bool
        XCTAssertEqual(browsePlayerBarVisible, false, "Expected dormant player/cinematics bar to be hidden on browse/home pages")

        // 5. Verify YouTube web top banner, search button, and Open App prompt are hidden
        let topBannerVisible = try await webView.evaluateJavaScript(
            "Array.from(document.querySelectorAll('ytm-mobile-topbar-renderer, ytd-masthead, button.topbar-button-search-button, a[href^=\"vnd.youtube://\"]')).some(el => getComputedStyle(el).display !== 'none')"
        ) as? Bool
        XCTAssertEqual(topBannerVisible, false, "Expected YouTube banner, web search, and Open App controls to be hidden")
    }

    @MainActor
    func testSearchFilterSPAndAdditionalUserScriptPreservation() async {
        let plain = YouTubeURLRouter.searchURL(for: "ios dev")
        XCTAssertFalse(plain.absoluteString.contains("&sp="))

        let filtered = YouTubeURLRouter.searchURL(
            for: "ios dev",
            filters: YouTubeSearchFilterOptions(
                uploadDate: .thisWeek,
                resultType: .video,
                duration: .medium,
                is4K: true,
                subtitlesCC: true
            )
        )
        XCTAssertTrue(filtered.absoluteString.contains("search_query=ios%20dev"))
        XCTAssertTrue(filtered.absoluteString.contains("&sp="))
        XCTAssertEqual(YouTubeExploreDestination.trending.url.absoluteString, "https://www.youtube.com/feed/trending")

        let wv = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let manager = FilterListManager()
        let extra = WKUserScript(source: "window.__tpExtra = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true)
        manager.registerAdditionalUserScript(extra, for: wv)
        await manager.loadAndCompileLocalLists()
        manager.applyCurrentConfiguration(to: wv)
        XCTAssertTrue(wv.configuration.userContentController.userScripts.contains(where: { $0.source.contains("__tpExtra") }))
    }
}

@MainActor
private final class LiveTestNavDelegate: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?

    func waitForFinish() async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
