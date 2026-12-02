import AppKit
import Foundation
import MediaPlayer
import TubePadCore
import WebKit

/// Manages the shared `browseWebView` and `playerWebView` instances with iPadOS Safari User-Agent,
/// shared session cookies, Brave content rule lists, Shorts redirects, and PiP/Mini-Player controls.
@MainActor
final class WebSessionManager: NSObject, ObservableObject {
    let browseWebView: WKWebView
    let playerWebView: WKWebView
    let pipController = PiPPanelController()
    weak var mainWindow: NSWindow?

    private weak var appState: AppState?
    private weak var filterManager: FilterListManager?
    private var lastLoadedPlayerURL: String?
    private var popupWindow: NSWindow?
    private var windowObservers: [NSObjectProtocol] = []
    private var autoEnteredPiPOnMinimize: Bool = false
    private var videoHistory: [URL] = []
    private var videoHistoryIndex: Int = -1
    private var remoteCommandsConfigured: Bool = false
    private var shouldAutoPlayOnPlayerFinish: Bool = false

    init(appState: AppState) {
        self.appState = appState
        self.filterManager = appState.filterManager

        let sharedStore = WKWebsiteDataStore.default()

        let browseConfig = Self.makeBaseConfiguration(dataStore: sharedStore)
        let playerConfig = Self.makeBaseConfiguration(dataStore: sharedStore)

        self.browseWebView = WKWebView(frame: .zero, configuration: browseConfig)
        self.playerWebView = WKWebView(frame: .zero, configuration: playerConfig)

        super.init()

        Self.configureWebView(browseWebView, role: "browse", handler: self)
        Self.configureWebView(playerWebView, role: "player", handler: self)

        filterManager?.registerWebViews(browse: browseWebView, player: playerWebView)
        configureRemoteCommandCenter()
    }

    func loadInitialHome() {
        loadBrowseURL(URL(string: "https://www.youtube.com/")!)
    }

    func loadBrowseURL(_ url: URL) {
        let target = YouTubeURLRouter.redirectShortsURLIfNeeded(
            url,
            blockShorts: filterManager?.preferences.blockShorts ?? true
        ) ?? url

        if let videoID = YouTubeURLRouter.extractVideoID(from: target),
           target.path.lowercased().hasPrefix("/watch") {
            _ = videoID
            openVideo(url: target)
            return
        }

        browseWebView.load(URLRequest(url: target))
    }

    func selectTopicTag(_ tag: TopicTagItem) {
        guard let titleData = try? JSONEncoder().encode(tag.title),
              let titleLiteral = String(data: titleData, encoding: .utf8) else {
            loadBrowseURL(tag.fallbackURL)
            return
        }
        let js = "Boolean(window.__tubepadSelectTopicTag && window.__tubepadSelectTopicTag(\(titleLiteral)));"
        browseWebView.evaluateJavaScript(js) { [weak self] result, _ in
            guard let self else { return }
            if (result as? Bool) != true {
                self.loadBrowseURL(tag.fallbackURL)
            }
        }
    }

    func openVideo(url: URL) {
        let cleaned = YouTubeURLRouter.cleanTrackingParameters(from: url)
        let finalURL = YouTubeURLRouter.redirectShortsURLIfNeeded(
            cleaned,
            blockShorts: filterManager?.preferences.blockShorts ?? true
        ) ?? cleaned

        appState?.hasActiveVideo = true
        appState?.isViewingPlayer = true
        if appState?.selectedTab == .filterSettings {
            appState?.selectedTab = .home
        }

        if lastLoadedPlayerURL != finalURL.absoluteString {
            lastLoadedPlayerURL = finalURL.absoluteString
            recordVideoInHistory(finalURL)
            playerWebView.load(URLRequest(url: finalURL))
        }
        syncNavigationAvailability()
    }

    func openGoogleSignIn() {
        let signInURL = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2F")!
        appState?.isViewingPlayer = false
        appState?.selectedTab = .home
        browseWebView.load(URLRequest(url: signInURL))
    }

    func expandMiniPlayer() {
        guard appState?.hasActiveVideo == true else { return }
        appState?.isViewingPlayer = true
        setMiniPlayerWebMode(false)
        if appState?.selectedTab == .filterSettings {
            appState?.selectedTab = .home
        }
    }

    func dockMiniPlayer() {
        guard appState?.hasActiveVideo == true else { return }
        appState?.isViewingPlayer = false
        setMiniPlayerWebMode(true)
    }

    func dismissMiniPlayer() {
        if pipController.isActive, let appState {
            pipController.exitPiP(
                webSession: self,
                appState: appState,
                restoreMainWindow: false,
                keepPlaying: false
            )
        }
        autoEnteredPiPOnMinimize = false
        pausePlayer()
        playerWebView.loadHTMLString("", baseURL: nil)
        lastLoadedPlayerURL = nil
        appState?.hasActiveVideo = false
        appState?.isViewingPlayer = false
        appState?.isPlaying = false
        appState?.isPiPActive = false
        appState?.activeVideoTitle = ""
        appState?.activeChannelName = ""
    }

    func pausePlayer() {
        playerWebView.evaluateJavaScript("if (window.__tubepadPlayerControl) window.__tubepadPlayerControl('pause');", completionHandler: nil)
    }

    func seekPlayer(by seconds: Double) {
        playerWebView.evaluateJavaScript("if (window.__tubepadSeekBy) window.__tubepadSeekBy(\(seconds));", completionHandler: nil)
    }

    func setPiPWebMode(_ enabled: Bool) {
        let flag = enabled ? "true" : "false"
        playerWebView.evaluateJavaScript("if (window.__tubepadSetPiPMode) window.__tubepadSetPiPMode(\(flag));", completionHandler: nil)
    }

    func setMiniPlayerWebMode(_ enabled: Bool) {
        let flag = enabled ? "true" : "false"
        playerWebView.evaluateJavaScript("if (window.__tubepadSetMiniPlayerMode) window.__tubepadSetMiniPlayerMode(\(flag));", completionHandler: nil)
    }

    func syncPlayerPresentationModes() {
        guard let appState else { return }
        if appState.isPiPActive {
            setMiniPlayerWebMode(false)
            setPiPWebMode(true)
        } else {
            setPiPWebMode(false)
            setMiniPlayerWebMode(appState.hasActiveVideo && !appState.isViewingPlayer)
        }
    }

    func fetchActiveVideoDimensions(completion: @escaping (Int, Int) -> Void) {
        playerWebView.evaluateJavaScript("""
        (() => {
            const v = document.querySelector('video.html5-main-video');
            return v ? [v.videoWidth || 0, v.videoHeight || 0] : [0, 0];
        })()
        """) { result, _ in
            if let arr = result as? [NSNumber], arr.count == 2 {
                completion(arr[0].intValue, arr[1].intValue)
            } else {
                completion(0, 0)
            }
        }
    }

    func preservePlayerPlayback(durationMs: Int = 2500) {
        playerWebView.evaluateJavaScript(
            "if (window.__tubepadPreservePlayback) window.__tubepadPreservePlayback(\(durationMs));",
            completionHandler: nil
        )
    }

    func togglePlayPause() {
        let target = activeMediaWebView
        target.evaluateJavaScript("if (window.__tubepadPlayerControl) window.__tubepadPlayerControl('togglePlay');", completionHandler: nil)
    }

    func togglePiP() {
        guard let appState, appState.hasActiveVideo else { return }
        autoEnteredPiPOnMinimize = false
        pipController.togglePiP(webSession: self, appState: appState)
    }

    func attachWindowLifecycleObservers(for window: NSWindow) {
        if mainWindow === window, !windowObservers.isEmpty {
            return
        }
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers.removeAll()
        mainWindow = window

        let nc = NotificationCenter.default

        windowObservers.append(nc.addObserver(forName: NSWindow.willMiniaturizeNotification, object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let appState = self.appState else { return }
                guard appState.hasActiveVideo else { return }
                if appState.isPlaying {
                    self.preservePlayerPlayback(durationMs: 4500)
                    if !self.pipController.isActive {
                        self.autoEnteredPiPOnMinimize = true
                        self.pipController.enterPiP(webSession: self, appState: appState, keepPlaying: true)
                    }
                } else {
                    // Fallback check in case user minimized immediately after starting playback
                    let isVideoPlaying = (try? await self.playerWebView.evaluateJavaScript(
                        "Boolean((() => { const v = document.querySelector('video.html5-main-video'); return v && !v.paused && !v.ended; })())"
                    )) as? Bool
                    guard isVideoPlaying == true else { return }
                    appState.isPlaying = true
                    self.preservePlayerPlayback(durationMs: 4500)
                    if !self.pipController.isActive {
                        self.autoEnteredPiPOnMinimize = true
                        self.pipController.enterPiP(webSession: self, appState: appState, keepPlaying: true)
                    }
                }
            }
        })

        windowObservers.append(nc.addObserver(forName: NSWindow.didMiniaturizeNotification, object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let appState = self.appState else { return }
                if appState.hasActiveVideo && (appState.isPlaying || self.autoEnteredPiPOnMinimize) {
                    self.preservePlayerPlayback(durationMs: 3500)
                }
            }
        })

        windowObservers.append(nc.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let appState = self.appState else { return }
                let shouldKeepPlaying = appState.isPlaying
                if shouldKeepPlaying {
                    self.preservePlayerPlayback(durationMs: 3000)
                }
                if self.autoEnteredPiPOnMinimize {
                    self.autoEnteredPiPOnMinimize = false
                    if self.pipController.isActive {
                        self.pipController.exitPiP(
                            webSession: self,
                            appState: appState,
                            restoreMainWindow: false,
                            keepPlaying: shouldKeepPlaying
                        )
                    }
                }
            }
        })

        let maximizeAndResizeEvents: [NSNotification.Name] = [
            NSWindow.willEnterFullScreenNotification,
            NSWindow.didEnterFullScreenNotification,
            NSWindow.willExitFullScreenNotification,
            NSWindow.didExitFullScreenNotification,
            NSWindow.willStartLiveResizeNotification,
            NSWindow.didEndLiveResizeNotification,
            NSWindow.didResizeNotification,
            NSWindow.didChangeOcclusionStateNotification
        ]
        for name in maximizeAndResizeEvents {
            windowObservers.append(nc.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let appState = self.appState else { return }
                    if appState.hasActiveVideo && appState.isPlaying {
                        self.preservePlayerPlayback(durationMs: 2500)
                    }
                }
            })
        }
    }

    func toggleFullscreen() {
        let target = activeMediaWebView
        target.evaluateJavaScript("if (window.__tubepadPlayerControl) window.__tubepadPlayerControl('toggleFullscreen');", completionHandler: nil)
    }

    func isFocusedInHTMLTextInput(completion: @escaping (Bool) -> Void) {
        let target = (appState?.isViewingPlayer == true) ? playerWebView : browseWebView
        target.evaluateJavaScript("Boolean(window.__tubepadIsTypingInPage && window.__tubepadIsTypingInPage());") { result, _ in
            completion((result as? Bool) ?? false)
        }
    }

    func goBack() {
        if appState?.isViewingPlayer == true {
            previousVideo()
        } else if browseWebView.canGoBack {
            browseWebView.goBack()
        } else if appState?.hasActiveVideo == true {
            previousVideo()
        }
        syncNavigationAvailability()
    }

    func goForward() {
        if appState?.isViewingPlayer == true {
            nextVideo()
        } else if browseWebView.canGoForward {
            browseWebView.goForward()
        } else if appState?.hasActiveVideo == true {
            nextVideo()
        }
        syncNavigationAvailability()
    }

    func previousVideo() {
        guard appState?.hasActiveVideo == true else { return }
        preservePlayerPlayback(durationMs: 4500)
        if videoHistoryIndex > 0 {
            videoHistoryIndex -= 1
            let target = videoHistory[videoHistoryIndex]
            loadPlayerVideoInstantly(target)
        } else if playerWebView.canGoBack {
            shouldAutoPlayOnPlayerFinish = true
            playerWebView.goBack()
        }
        syncNavigationAvailability()
    }

    func nextVideo() {
        guard appState?.hasActiveVideo == true else { return }
        preservePlayerPlayback(durationMs: 4500)
        if videoHistoryIndex + 1 < videoHistory.count {
            videoHistoryIndex += 1
            let target = videoHistory[videoHistoryIndex]
            loadPlayerVideoInstantly(target)
        } else if playerWebView.canGoForward {
            shouldAutoPlayOnPlayerFinish = true
            playerWebView.goForward()
        } else {
            playerWebView.evaluateJavaScript("window.__tubepadPlayNextVideo ? window.__tubepadPlayNextVideo() : '';") { [weak self] result, _ in
                guard let self, let nextID = result as? String,
                      !nextID.isEmpty, nextID != "nextVideo",
                      let url = URL(string: "https://www.youtube.com/watch?v=\(nextID)") else {
                    return
                }
                self.lastLoadedPlayerURL = url.absoluteString
                self.recordVideoInHistory(url)
                self.syncNavigationAvailability()
            }
        }
        syncNavigationAvailability()
    }

    private func loadPlayerVideoInstantly(_ target: URL) {
        lastLoadedPlayerURL = target.absoluteString
        preservePlayerPlayback(durationMs: 4500)
        if let videoID = YouTubeURLRouter.extractVideoID(from: target),
           let data = try? JSONEncoder().encode(videoID),
           let idLiteral = String(data: data, encoding: .utf8) {
            playerWebView.evaluateJavaScript("Boolean(window.__tubepadPlayVideoID && window.__tubepadPlayVideoID(\(idLiteral)));") { [weak self] result, _ in
                guard let self else { return }
                if (result as? Bool) != true {
                    self.shouldAutoPlayOnPlayerFinish = true
                    self.playerWebView.load(URLRequest(url: target))
                }
            }
        } else {
            shouldAutoPlayOnPlayerFinish = true
            playerWebView.load(URLRequest(url: target))
        }
    }

    func syncNavigationAvailability() {
        guard let appState else { return }
        let hasPrevVideo = (videoHistoryIndex > 0) || playerWebView.canGoBack
        let hasNextVideo = (videoHistoryIndex + 1 < videoHistory.count) || playerWebView.canGoForward || appState.hasActiveVideo
        if appState.isViewingPlayer {
            appState.canGoBack = hasPrevVideo
            appState.canGoForward = hasNextVideo
        } else {
            appState.canGoBack = browseWebView.canGoBack || (appState.hasActiveVideo && hasPrevVideo)
            appState.canGoForward = browseWebView.canGoForward || (appState.hasActiveVideo && hasNextVideo)
        }
    }

    private func recordVideoInHistory(_ url: URL) {
        let newID = YouTubeURLRouter.extractVideoID(from: url)
        if videoHistoryIndex >= 0 && videoHistoryIndex < videoHistory.count {
            let current = videoHistory[videoHistoryIndex]
            if let newID, YouTubeURLRouter.extractVideoID(from: current) == newID {
                return
            }
            if current.absoluteString == url.absoluteString {
                return
            }
        }
        if videoHistoryIndex + 1 < videoHistory.count {
            videoHistory.removeSubrange((videoHistoryIndex + 1)..<videoHistory.count)
        }
        videoHistory.append(url)
        videoHistoryIndex = videoHistory.count - 1
    }

    private func configureRemoteCommandCenter() {
        guard !remoteCommandsConfigured else { return }
        remoteCommandsConfigured = true
        let commandCenter = MPRemoteCommandCenter.shared()

        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.previousVideo()
            }
            return .success
        }

        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.nextVideo()
            }
            return .success
        }

        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.togglePlayPause()
            }
            return .success
        }

        commandCenter.playCommand.isEnabled = true
        commandCenter.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                _ = try? await self?.playerWebView.evaluateJavaScript("if (window.__tubepadPlayerControl) window.__tubepadPlayerControl('play');")
            }
            return .success
        }

        commandCenter.pauseCommand.isEnabled = true
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.pausePlayer()
            }
            return .success
        }
    }

    private func updateNowPlayingInfo(
        title: String,
        channel: String,
        isPlaying: Bool,
        elapsed: Double,
        duration: Double
    ) {
        let center = MPNowPlayingInfoCenter.default()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title.isEmpty ? "TubePad" : title,
            MPMediaItemPropertyArtist: channel.isEmpty ? "YouTube" : channel,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed
        ]
        if duration.isFinite && duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }

    func reload() {
        if appState?.isViewingPlayer == true {
            playerWebView.reload()
        } else {
            browseWebView.reload()
        }
    }

    private var activeMediaWebView: WKWebView {
        if appState?.hasActiveVideo == true {
            return playerWebView
        }
        return browseWebView
    }

    // MARK: - WebKit Configuration

    private static func makeBaseConfiguration(dataStore: WKWebsiteDataStore) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        return config
    }

    private static func configureWebView(
        _ webView: WKWebView,
        role: String,
        handler: WebSessionManager
    ) {
        let darkGrayBg = NSColor(calibratedRed: 18 / 255, green: 18 / 255, blue: 20 / 255, alpha: 1)
        webView.customUserAgent = TubePadCoreInfo.iPadSafariUserAgent
        webView.underPageBackgroundColor = darkGrayBg
        webView.wantsLayer = true
        webView.layer?.backgroundColor = darkGrayBg.cgColor
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.navigationDelegate = handler
        webView.uiDelegate = handler

        let controller = webView.configuration.userContentController
        controller.add(handler, name: "tubePadBridge")
        let roleScript = WKUserScript(
            source: "window.__tubepadRole = '\(role)';",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
        controller.addUserScript(roleScript)
    }
}

// MARK: - WKNavigationDelegate

extension WebSessionManager: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        // Redirect `/shorts/<id>` -> `/watch?v=<id>` when Block Shorts is enabled
        if let redirected = YouTubeURLRouter.redirectShortsURLIfNeeded(
            url,
            blockShorts: filterManager?.preferences.blockShorts ?? true
        ) {
            decisionHandler(.cancel)
            openVideo(url: redirected)
            return
        }

        // Forward video watch links from browse pane into dedicated Player pane (preserving feed scroll)
        if webView === browseWebView,
           navigationAction.targetFrame?.isMainFrame == true,
           url.path.lowercased().hasPrefix("/watch"),
           YouTubeURLRouter.extractVideoID(from: url) != nil {
            decisionHandler(.cancel)
            openVideo(url: url)
            return
        }

        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if webView === browseWebView {
            appState?.isLoadingPage = true
            appState?.isBrowseReady = false
        } else if webView === playerWebView {
            appState?.isPlayerReady = false
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let role = (webView === browseWebView) ? "browse" : "player"
        webView.evaluateJavaScript("window.__tubepadRole = '\(role)';", completionHandler: nil)
        filterManager?.pushLiveDOMUpdate(to: webView)

        if webView === browseWebView {
            appState?.isLoadingPage = false
            appState?.isBrowseReady = true
            appState?.currentBrowseURLString = webView.url?.absoluteString ?? ""
        } else if webView === playerWebView {
            appState?.isPlayerReady = true
            if let url = webView.url, YouTubeURLRouter.extractVideoID(from: url) != nil {
                lastLoadedPlayerURL = url.absoluteString
                recordVideoInHistory(url)
            }
            if shouldAutoPlayOnPlayerFinish {
                shouldAutoPlayOnPlayerFinish = false
                preservePlayerPlayback(durationMs: 3500)
                playerWebView.evaluateJavaScript("if (window.__tubepadPlayerControl) window.__tubepadPlayerControl('play');", completionHandler: nil)
            }
            syncPlayerPresentationModes()
        }
        syncNavigationAvailability()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === browseWebView {
            appState?.isLoadingPage = false
            appState?.isBrowseReady = true
        } else if webView === playerWebView {
            appState?.isPlayerReady = true
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === browseWebView {
            appState?.isLoadingPage = false
            appState?.isBrowseReady = true
        } else if webView === playerWebView {
            appState?.isPlayerReady = true
        }
    }
}

// MARK: - WKUIDelegate

extension WebSessionManager: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Handle Google OAuth / YouTube popups cleanly in-app
        if let url = navigationAction.request.url {
            if url.host?.contains("accounts.google.com") == true || url.host?.contains("accounts.youtube.com") == true {
                let popupWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 680), configuration: configuration)
                popupWebView.customUserAgent = TubePadCoreInfo.iPadSafariUserAgent
                popupWebView.navigationDelegate = self
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 520, height: 680),
                    styleMask: [.titled, .closable, .resizable],
                    backing: .buffered,
                    defer: false
                )
                window.title = "Sign in to YouTube"
                window.center()
                window.contentView = popupWebView
                window.makeKeyAndOrderFront(nil)
                self.popupWindow = window
                return popupWebView
            }
            loadBrowseURL(url)
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let popupWindow, popupWindow.contentView === webView {
            popupWindow.close()
            self.popupWindow = nil
        }
    }
}

// MARK: - WKScriptMessageHandler

extension WebSessionManager: WKScriptMessageHandler {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "tubePadBridge",
              let payload = message.body as? [String: Any],
              let type = payload["type"] as? String else {
            return
        }

        switch type {
        case "openVideo":
            if let urlStr = payload["url"] as? String, let url = URL(string: urlStr) {
                openVideo(url: url)
            }

        case "toggleNativePiP":
            togglePiP()

        case "previousVideo":
            previousVideo()

        case "nextVideo":
            nextVideo()

        case "stateUpdate":
            if let isPlayerMessage = (message.webView === playerWebView) as Bool?, isPlayerMessage {
                let isPlaying = payload["isPlaying"] as? Bool ?? false
                let title = payload["videoTitle"] as? String ?? ""
                let channel = payload["channelName"] as? String ?? ""
                let activeVid = payload["videoID"] as? String ?? ""
                let elapsed = payload["currentTime"] as? Double ?? 0
                let duration = payload["duration"] as? Double ?? 0
                let isPiP = (payload["isPiP"] as? Bool ?? false) || pipController.isActive
                let videoWidth = payload["videoWidth"] as? Int ?? 0
                let videoHeight = payload["videoHeight"] as? Int ?? 0

                if !activeVid.isEmpty,
                   let vidURL = URL(string: "https://www.youtube.com/watch?v=\(activeVid)") {
                    if YouTubeURLRouter.extractVideoID(from: URL(string: lastLoadedPlayerURL ?? "") ?? vidURL) != activeVid {
                        lastLoadedPlayerURL = vidURL.absoluteString
                        recordVideoInHistory(vidURL)
                        syncNavigationAvailability()
                    }
                } else if let urlStr = payload["url"] as? String,
                          let currentURL = URL(string: urlStr),
                          YouTubeURLRouter.extractVideoID(from: currentURL) != nil {
                    let cleaned = YouTubeURLRouter.cleanTrackingParameters(from: currentURL)
                    if lastLoadedPlayerURL != cleaned.absoluteString {
                        lastLoadedPlayerURL = cleaned.absoluteString
                        recordVideoInHistory(cleaned)
                        syncNavigationAvailability()
                    }
                }

                if appState?.isPlaying != isPlaying {
                    appState?.isPlaying = isPlaying
                }
                if !title.isEmpty && appState?.activeVideoTitle != title {
                    appState?.activeVideoTitle = title
                }
                if !channel.isEmpty && appState?.activeChannelName != channel {
                    appState?.activeChannelName = channel
                }
                updateNowPlayingInfo(
                    title: title.isEmpty ? (appState?.activeVideoTitle ?? "") : title,
                    channel: channel.isEmpty ? (appState?.activeChannelName ?? "") : channel,
                    isPlaying: isPlaying,
                    elapsed: elapsed,
                    duration: duration
                )
                if appState?.isPiPActive != isPiP {
                    appState?.isPiPActive = isPiP
                }
                if videoWidth > 0 && videoHeight > 0 {
                    if appState?.activeVideoWidth != videoWidth {
                        appState?.activeVideoWidth = videoWidth
                    }
                    if appState?.activeVideoHeight != videoHeight {
                        appState?.activeVideoHeight = videoHeight
                    }
                    if pipController.isActive {
                        pipController.updateVideoDimensions(width: videoWidth, height: videoHeight)
                    }
                }
            }

            if let rawChannels = payload["channels"] as? [[String: String]], !rawChannels.isEmpty {
                let parsed = rawChannels.compactMap { dict -> SidebarLinkItem? in
                    guard let title = dict["title"], let path = dict["path"], !title.isEmpty else { return nil }
                    return SidebarLinkItem(title: title, pathOrURL: path)
                }
                if !parsed.isEmpty && parsed != appState?.subscribedChannels {
                    appState?.subscribedChannels = parsed
                }
            }

            if let rawPlaylists = payload["playlists"] as? [[String: String]], !rawPlaylists.isEmpty {
                var merged = [
                    SidebarLinkItem(title: "Watch Later", pathOrURL: "/playlist?list=WL"),
                    SidebarLinkItem(title: "Liked Videos", pathOrURL: "/playlist?list=LL"),
                    SidebarLinkItem(title: "History", pathOrURL: "/feed/history")
                ]
                for dict in rawPlaylists {
                    if let title = dict["title"], let path = dict["path"], !title.isEmpty {
                        let item = SidebarLinkItem(title: title, pathOrURL: path)
                        if !merged.contains(item) {
                            merged.append(item)
                        }
                    }
                }
                if merged != appState?.playlists {
                    appState?.playlists = merged
                }
            }

            if let rawTopics = payload["topics"] as? [String], !rawTopics.isEmpty {
                let blockShorts = filterManager?.preferences.blockShorts ?? true
                let filtered = rawTopics.filter { !(blockShorts && $0.caseInsensitiveCompare("Shorts") == .orderedSame) }
                let mapped = filtered.map { TopicTagItem(title: $0) }
                if !mapped.isEmpty && mapped != appState?.topicTags {
                    appState?.topicTags = mapped
                }
            }

        default:
            break
        }
    }
}
