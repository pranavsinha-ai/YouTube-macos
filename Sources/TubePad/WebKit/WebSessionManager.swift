import Foundation
import MediaPlayer
import SwiftUI
import TubePadCore
import WebKit

#if os(macOS)
import AppKit
#elseif os(iOS)
import AVFoundation
import UIKit
#endif

/// Manages the shared `browseWebView` and `playerWebView` instances with iPadOS Safari User-Agent,
/// shared session cookies, Brave content rule lists, Shorts redirects, and PiP/Mini-Player controls.
@MainActor
final class WebSessionManager: NSObject, ObservableObject {
    let browseWebView: WKWebView
    let playerWebView: WKWebView
    #if os(macOS)
    let pipController = PiPPanelController()
    weak var mainWindow: NSWindow?
    private var popupWindow: NSWindow?
    private var windowObservers: [NSObjectProtocol] = []
    private var autoEnteredPiPOnMinimize: Bool = false
    #elseif os(iOS)
    private var appLifecycleObservers: [NSObjectProtocol] = []
    private var autoEnteredSystemPiPOnMinimize: Bool = false
    private var isIOSBackgroundTransitionActive: Bool = false
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif

    private weak var appState: AppState?
    private weak var filterManager: FilterListManager?
    private var lastLoadedPlayerURL: String?
    private var videoHistory: [URL] = []
    private var videoHistoryIndex: Int = -1
    private var remoteCommandsConfigured: Bool = false
    private var shouldAutoPlayOnPlayerFinish: Bool = false

    init(appState: AppState) {
        self.appState = appState
        self.filterManager = appState.filterManager

        #if os(iOS)
        Self.configureAudioSession()
        #endif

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
        #if os(iOS)
        attachIOSLifecycleObservers()
        startWatchWellnessTimer()
        #endif
    }

    #if os(iOS)
    static func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            // Keep playback functional even if simulator or transient interruption rejects activation
        }
    }
    #endif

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

        #if os(macOS)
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
        #elseif os(iOS)
        let shouldLoadNewURL = (lastLoadedPlayerURL != finalURL.absoluteString)
        if shouldLoadNewURL {
            lastLoadedPlayerURL = finalURL.absoluteString
            if appState?.isIncognito != true {
                recordVideoInHistory(finalURL)
            }
        }

        // Transition UI to full-bleed player first, then trigger load after SwiftUI lays out the visible full-screen frame
        // so WebKit attaches hardware video layers cleanly on the very first video.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.appState?.isPlayerControlsVisible = false
            self.appState?.hasActiveVideo = true
            self.appState?.isViewingPlayer = true
            if self.appState?.selectedTab == .filterSettings {
                self.appState?.selectedTab = .home
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.playerWebView.setNeedsLayout()
                self.playerWebView.layoutIfNeeded()
                if shouldLoadNewURL {
                    self.appState?.isPlayerReady = false
                    self.playerWebView.load(URLRequest(url: finalURL))
                } else {
                    self.playerWebView.evaluateJavaScript(
                        "window.__tubepadSetControlsVisible && window.__tubepadSetControlsVisible(false); window.dispatchEvent(new Event('resize'));",
                        completionHandler: nil
                    )
                }
                self.syncNavigationAvailability()
            }
        }
        #endif
    }

    func openGoogleSignIn() {
        let signInURL = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2F")!
        appState?.isViewingPlayer = false
        appState?.selectedTab = .home
        browseWebView.load(URLRequest(url: signInURL))
    }

    func expandMiniPlayer() {
        guard appState?.hasActiveVideo == true else { return }
        #if os(iOS)
        appState?.isPlayerControlsVisible = false
        #endif
        appState?.isViewingPlayer = true
        setMiniPlayerWebMode(false)
        if appState?.selectedTab == .filterSettings {
            appState?.selectedTab = .home
        }
        #if os(iOS)
        playerWebView.setNeedsLayout()
        playerWebView.layoutIfNeeded()
        playerWebView.evaluateJavaScript("window.dispatchEvent(new Event('resize')); if (window.__tubepadSetControlsVisible) window.__tubepadSetControlsVisible(false);", completionHandler: nil)
        #endif
    }

    func dockMiniPlayer() {
        guard appState?.hasActiveVideo == true else { return }
        #if os(iOS)
        appState?.isPlayerControlsVisible = false
        #endif
        appState?.isViewingPlayer = false
        setMiniPlayerWebMode(true)
    }

    func dismissMiniPlayer() {
        #if os(macOS)
        if pipController.isActive, let appState {
            pipController.exitPiP(
                webSession: self,
                appState: appState,
                restoreMainWindow: false,
                keepPlaying: false
            )
        }
        autoEnteredPiPOnMinimize = false
        #elseif os(iOS)
        playerWebView.evaluateJavaScript("""
        (() => {
            if (document.pictureInPictureElement) document.exitPictureInPicture().catch(() => {});
            const v = document.querySelector('video.html5-main-video');
            if (v && v.webkitPresentationMode === 'picture-in-picture' && typeof v.webkitSetPresentationMode === 'function') {
                v.webkitSetPresentationMode('inline');
            }
        })();
        """, completionHandler: nil)
        #endif
        pausePlayer()
        playerWebView.loadHTMLString("", baseURL: nil)
        lastLoadedPlayerURL = nil
        appState?.hasActiveVideo = false
        appState?.isViewingPlayer = false
        appState?.isPlaying = false
        appState?.isPiPActive = false
        #if os(iOS)
        appState?.isPlayerControlsVisible = false
        #endif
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
        #if os(macOS)
        if appState.isPiPActive {
            setMiniPlayerWebMode(false)
            setPiPWebMode(true)
        } else {
            setPiPWebMode(false)
            setMiniPlayerWebMode(appState.hasActiveVideo && !appState.isViewingPlayer)
        }
        #elseif os(iOS)
        // On iPadOS, system PiP runs natively inside AVPictureInPictureController while the inline WebView
        // remains unhidden; never apply macOS's transparent-chrome `.tubepad-pip-mode` override.
        setPiPWebMode(false)
        setMiniPlayerWebMode(!appState.isPiPActive && appState.hasActiveVideo && !appState.isViewingPlayer)
        #endif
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
        #if os(macOS)
        autoEnteredPiPOnMinimize = false
        pipController.togglePiP(webSession: self, appState: appState)
        #elseif os(iOS)
        Self.configureAudioSession()
        preservePlayerPlayback(durationMs: 4500)
        playerWebView.evaluateJavaScript(
            "Boolean(window.__tubepadToggleSystemPiP && window.__tubepadToggleSystemPiP());",
            completionHandler: nil
        )
        #endif
    }

    #if os(iOS)
    private func attachIOSLifecycleObservers() {
        guard appLifecycleObservers.isEmpty else { return }
        let nc = NotificationCenter.default

        appLifecycleObservers.append(
            nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.handleIOSAppMinimizing()
                }
            }
        )

        appLifecycleObservers.append(
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.keepBackgroundPlaybackAliveOnDidEnterBackground()
                }
            }
        )

        appLifecycleObservers.append(
            nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.handleIOSAppBecomingActive()
                }
            }
        )
    }

    private func beginTemporaryBackgroundTask() {
        endTemporaryBackgroundTask()
        let app = UIApplication.shared
        backgroundTaskID = app.beginBackgroundTask(withName: "TubePadPlaybackTransition") { [weak self] in
            Task { @MainActor in
                self?.endTemporaryBackgroundTask()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.endTemporaryBackgroundTask()
        }
    }

    private func endTemporaryBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        let taskID = backgroundTaskID
        backgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(taskID)
    }

    private func handleIOSAppMinimizing() {
        guard let appState, appState.hasActiveVideo else { return }
        guard !isIOSBackgroundTransitionActive else { return }
        isIOSBackgroundTransitionActive = true

        beginTemporaryBackgroundTask()
        Self.configureAudioSession()
        playerWebView.setAllMediaPlaybackSuspended(false, completionHandler: nil)

        if appState.isPlaying {
            preservePlayerPlayback(durationMs: 10000)
            enterIPadSystemPiPIfNeeded()
        } else {
            playerWebView.evaluateJavaScript(
                "Boolean((() => { const v = document.querySelector('video.html5-main-video'); return v && !v.paused && !v.ended; })())"
            ) { [weak self] result, _ in
                guard let self, (result as? Bool) == true else { return }
                self.appState?.isPlaying = true
                self.preservePlayerPlayback(durationMs: 10000)
                self.enterIPadSystemPiPIfNeeded()
            }
        }
    }

    private func keepBackgroundPlaybackAliveOnDidEnterBackground() {
        guard let appState, appState.hasActiveVideo else { return }
        beginTemporaryBackgroundTask()
        Self.configureAudioSession()
        playerWebView.setAllMediaPlaybackSuspended(false, completionHandler: nil)

        if !isIOSBackgroundTransitionActive {
            handleIOSAppMinimizing()
            return
        }

        if appState.isPlaying {
            preservePlayerPlayback(durationMs: 10000)
            playerWebView.evaluateJavaScript("""
            (() => {
                const v = document.querySelector('video.html5-main-video');
                if (v && v.paused && !v.ended && !window.__tubepadUserPaused) {
                    v.play().catch(() => {});
                }
            })();
            """, completionHandler: nil)
            if !appState.isPiPActive {
                triggerNativeWebKitPiPFallbackIfNeeded()
            }
        }
    }

    private func handleIOSAppBecomingActive() {
        isIOSBackgroundTransitionActive = false
        endTemporaryBackgroundTask()
        guard let appState, appState.hasActiveVideo else { return }
        Self.configureAudioSession()
        playerWebView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
        if appState.isPlaying {
            preservePlayerPlayback(durationMs: 3500)
        }
        if autoEnteredSystemPiPOnMinimize {
            autoEnteredSystemPiPOnMinimize = false
            exitIPadSystemPiPIfNeeded()
        }
        playerWebView.setNeedsLayout()
        playerWebView.layoutIfNeeded()
    }

    private func enterIPadSystemPiPIfNeeded() {
        playerWebView.evaluateJavaScript("""
        (() => {
            const v = document.querySelector('video.html5-main-video');
            if (!v) return false;
            try {
                v.playsInline = true;
                v.setAttribute('playsinline', '');
                v.setAttribute('webkit-playsinline', '');
                v.disablePictureInPicture = false;
                v.removeAttribute('disablepictureinpicture');
                v.removeAttribute('controlsList');
                v.setAttribute('autopictureinpicture', '');
                if ('autoPictureInPicture' in v) v.autoPictureInPicture = true;
                if (typeof window.__tubepadPreservePlayback === 'function') {
                    window.__tubepadPreservePlayback(10000);
                }
                if (v.paused && !v.ended && !window.__tubepadUserPaused) {
                    v.play().catch(() => {});
                }
                if (v.webkitPresentationMode === 'picture-in-picture' || document.pictureInPictureElement) {
                    return true;
                }
                if (typeof v.webkitSupportsPresentationMode === 'function' &&
                    v.webkitSupportsPresentationMode('picture-in-picture')) {
                    v.webkitSetPresentationMode('picture-in-picture');
                    return true;
                }
                if (!document.pictureInPictureElement && typeof v.requestPictureInPicture === 'function') {
                    v.requestPictureInPicture().catch(() => {});
                    return true;
                }
            } catch (_) {}
            return false;
        })();
        """) { [weak self] result, _ in
            guard let self else { return }
            if (result as? Bool) == true {
                self.autoEnteredSystemPiPOnMinimize = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                self?.triggerNativeWebKitPiPFallbackIfNeeded()
            }
        }
    }

    private func triggerNativeWebKitPiPFallbackIfNeeded() {
        guard let appState, appState.hasActiveVideo, appState.isPlaying else { return }
        if appState.isPiPActive {
            autoEnteredSystemPiPOnMinimize = true
            return
        }

        let isShowingSel = NSSelectorFromString("_isShowingVideoPictureInPicture")
        let canToggleSel = NSSelectorFromString("_canTogglePictureInPicture")
        let toggleSel = NSSelectorFromString("_togglePictureInPicture")

        var isShowing = false
        if let m = class_getInstanceMethod(type(of: playerWebView), isShowingSel) {
            typealias GetterFn = @convention(c) (AnyObject, Selector) -> Bool
            let fn = unsafeBitCast(method_getImplementation(m), to: GetterFn.self)
            isShowing = fn(playerWebView, isShowingSel)
        }
        if isShowing {
            autoEnteredSystemPiPOnMinimize = true
            return
        }

        if let canM = class_getInstanceMethod(type(of: playerWebView), canToggleSel),
           let toggleM = class_getInstanceMethod(type(of: playerWebView), toggleSel) {
            typealias CanFn = @convention(c) (AnyObject, Selector) -> Bool
            typealias ToggleFn = @convention(c) (AnyObject, Selector) -> Void
            let canFn = unsafeBitCast(method_getImplementation(canM), to: CanFn.self)
            if canFn(playerWebView, canToggleSel) {
                let toggleFn = unsafeBitCast(method_getImplementation(toggleM), to: ToggleFn.self)
                toggleFn(playerWebView, toggleSel)
                autoEnteredSystemPiPOnMinimize = true
            }
        }
        playerWebView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
    }

    private func exitIPadSystemPiPIfNeeded() {
        playerWebView.evaluateJavaScript("""
        (() => {
            const v = document.querySelector('video.html5-main-video');
            if (v && v.webkitPresentationMode === 'picture-in-picture' && typeof v.webkitSetPresentationMode === 'function') {
                v.webkitSetPresentationMode('inline');
            }
            if (document.pictureInPictureElement) {
                document.exitPictureInPicture().catch(() => {});
            }
        })();
        """, completionHandler: nil)
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            handleIOSAppMinimizing()
        case .background:
            keepBackgroundPlaybackAliveOnDidEnterBackground()
        case .active:
            handleIOSAppBecomingActive()
        @unknown default:
            break
        }
    }

    func closeOAuthPopup() {
        appState?.oauthPopupWebView = nil
    }

    private var watchWellnessTimer: Timer?

    private func startWatchWellnessTimer() {
        watchWellnessTimer?.invalidate()
        watchWellnessTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let appState = self.appState else { return }
                guard appState.hasActiveVideo && appState.isPlaying else { return }
                appState.sessionWatchSeconds += 1
                let limitSeconds = Double(appState.dailyWatchReminderMinutes) * 60
                if limitSeconds > 0 && Int(appState.sessionWatchSeconds) == Int(limitSeconds) {
                    appState.showBreakReminder = true
                    self.pausePlayer()
                }
            }
        }
    }

    func setPlaybackSpeed(_ rate: Double) {
        appState?.playbackSpeed = rate
        appState?.triggerHaptic(.light)
        playerWebView.evaluateJavaScript("""
        (() => {
            const p = document.getElementById('movie_player');
            const v = document.querySelector('video.html5-main-video');
            if (p && typeof p.setPlaybackRate === 'function') p.setPlaybackRate(\(rate));
            if (v) v.playbackRate = \(rate);
        })();
        """, completionHandler: nil)
    }

    func toggleCaptions() {
        appState?.triggerHaptic(.light)
        playerWebView.evaluateJavaScript("""
        (() => {
            const btn = document.querySelector('.ytp-subtitles-button, button[aria-label*="Captions"], button[aria-label*="Subtitles"]');
            if (btn) btn.click();
            return btn ? btn.getAttribute('aria-pressed') === 'true' : false;
        })();
        """) { [weak self] res, _ in
            if let on = res as? Bool {
                self?.appState?.captionsEnabled = on
            } else {
                self?.appState?.captionsEnabled.toggle()
            }
        }
    }

    func toggleStatsForNerds() {
        appState?.statsForNerdsEnabled.toggle()
        appState?.triggerHaptic(.light)
        playerWebView.evaluateJavaScript("""
        (() => {
            const p = document.getElementById('movie_player');
            if (p && typeof p.showVideoInfo === 'function' && typeof p.isVideoInfoVisible === 'function') {
                if (p.isVideoInfoVisible()) p.hideVideoInfo(); else p.showVideoInfo();
            } else if (p && typeof p.showVideoInfo === 'function') {
                p.showVideoInfo();
            }
        })();
        """, completionHandler: nil)
    }

    func toggleRestrictedMode(_ enabled: Bool) {
        appState?.restrictedModeEnabled = enabled
        let prefValue = enabled ? "f2=8000000" : ""
        let store = WKWebsiteDataStore.default().httpCookieStore
        if let cookie = HTTPCookie(properties: [
            .domain: ".youtube.com",
            .path: "/",
            .name: "PREF",
            .value: prefValue,
            .secure: "TRUE"
        ]) {
            store.setCookie(cookie) { [weak self] in
                Task { @MainActor in
                    self?.browseWebView.reload()
                }
            }
        }
    }

    func toggleIncognito(_ enabled: Bool) {
        appState?.isIncognito = enabled
        appState?.triggerHaptic(.medium)
        if enabled {
            appState?.dismissSuggestions()
        }
    }
    #endif

    #if os(macOS)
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
    #endif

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
        #if os(iOS)
        if appState?.isIncognito == true { return }
        #endif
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
        #if os(iOS)
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        #endif
        return config
    }

    private static func configureWebView(
        _ webView: WKWebView,
        role: String,
        handler: WebSessionManager
    ) {
        webView.customUserAgent = TubePadCoreInfo.iPadSafariUserAgent
        #if os(macOS)
        let darkGrayBg = NSColor(calibratedRed: 18 / 255, green: 18 / 255, blue: 20 / 255, alpha: 1)
        webView.underPageBackgroundColor = darkGrayBg
        webView.wantsLayer = true
        webView.layer?.backgroundColor = darkGrayBg.cgColor
        webView.allowsMagnification = true
        webView.allowsBackForwardNavigationGestures = true
        #elseif os(iOS)
        let darkGrayBg = UIColor(red: 18 / 255, green: 18 / 255, blue: 20 / 255, alpha: 1)
        webView.isOpaque = true
        webView.backgroundColor = darkGrayBg
        webView.scrollView.backgroundColor = darkGrayBg
        webView.underPageBackgroundColor = darkGrayBg
        webView.scrollView.isScrollEnabled = true
        webView.scrollView.bounces = true
        webView.scrollView.alwaysBounceVertical = true
        webView.scrollView.delaysContentTouches = false
        webView.scrollView.canCancelContentTouches = true
        webView.scrollView.keyboardDismissMode = .onDrag
        webView.allowsBackForwardNavigationGestures = false
        #endif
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
        if let filterManager = handler.filterManager {
            filterManager.registerAdditionalUserScript(roleScript, for: webView)
            #if os(iOS)
            if let scrollScript = makeIPadOSScrollFixUserScript() {
                filterManager.registerAdditionalUserScript(scrollScript, for: webView)
            }
            #endif
        } else {
            controller.addUserScript(roleScript)
            #if os(iOS)
            if let scrollScript = makeIPadOSScrollFixUserScript() {
                controller.addUserScript(scrollScript)
            }
            #endif
        }
    }

    #if os(iOS)
    private static func makeIPadOSScrollFixUserScript() -> WKUserScript? {
        let js = """
        (() => {
            if (window.__tubepadIPadScrollFixInstalled) return;
            window.__tubepadIPadScrollFixInstalled = true;

            const css = `
                html:not(.tubepad-miniplayer-mode):not(.tubepad-pip-mode) {
                    overflow-x: clip !important;
                    overflow-y: visible !important;
                    height: auto !important;
                    min-height: 100% !important;
                    -webkit-overflow-scrolling: touch !important;
                    touch-action: pan-y pinch-zoom !important;
                }
                html:not(.tubepad-miniplayer-mode):not(.tubepad-pip-mode) body,
                html:not(.tubepad-miniplayer-mode):not(.tubepad-pip-mode) ytm-app,
                html:not(.tubepad-miniplayer-mode):not(.tubepad-pip-mode) ytd-app,
                html:not(.tubepad-miniplayer-mode):not(.tubepad-pip-mode) .page-container,
                html:not(.tubepad-miniplayer-mode):not(.tubepad-pip-mode) ytm-browse,
                html:not(.tubepad-miniplayer-mode):not(.tubepad-pip-mode) ytm-search,
                html:not(.tubepad-miniplayer-mode):not(.tubepad-pip-mode) ytm-section-list-renderer,
                html:not(.tubepad-miniplayer-mode):not(.tubepad-pip-mode) ytm-watch {
                    overflow-x: clip !important;
                    overflow-y: visible !important;
                    height: auto !important;
                    min-height: 0 !important;
                    max-height: none !important;
                    position: static !important;
                    touch-action: pan-y pinch-zoom !important;
                }
                html:not(.tubepad-miniplayer-mode):not(.tubepad-pip-mode) .related-items-container {
                    overflow-y: auto !important;
                    -webkit-overflow-scrolling: touch !important;
                    touch-action: pan-y pinch-zoom !important;
                }
                /* iPadOS Official Watch Screen Layout (flush 16:9 left video + pure black + rounded comments card + right up-next rail) */
                html.tubepad-player-mode,
                html.tubepad-player-mode body,
                html.tubepad-player-mode ytm-app,
                html.tubepad-player-mode ytd-app,
                html.tubepad-player-mode .page-container,
                html.tubepad-player-mode ytm-watch {
                    background: #000000 !important;
                }
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-watch .player-container,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-watch #player-container-id,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) #player-container-id {
                    display: block !important;
                    visibility: visible !important;
                    opacity: 1 !important;
                    padding: 0 !important;
                    margin: 0 !important;
                    background: #000000 !important;
                }
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) #movie_player,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .html5-video-player,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .html5-video-container,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) video.html5-main-video {
                    display: block !important;
                    visibility: visible !important;
                    opacity: 1 !important;
                    border-radius: 0 !important;
                    border: none !important;
                    box-shadow: none !important;
                    background: #000000 !important;
                }
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-slim-video-metadata-section-renderer,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytd-watch-metadata {
                    border: none !important;
                    border-radius: 0 !important;
                    background: transparent !important;
                    padding: 12px 16px 8px 16px !important;
                    margin: 0 !important;
                }
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-comments-entry-point-header-renderer,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-comment-section-renderer,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytd-comments#comments {
                    border: none !important;
                    border-radius: 14px !important;
                    background: rgba(255, 255, 255, 0.08) !important;
                    margin: 6px 16px 14px 16px !important;
                    padding: 10px 14px !important;
                }
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-single-column-watch-next-results-renderer > ytm-item-section-renderer {
                    border: none !important;
                    border-radius: 0 !important;
                    background: transparent !important;
                    margin: 0 !important;
                    padding: 0 !important;
                }
                @media (min-width: 820px) {
                    html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-watch,
                    html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-watch .player-container,
                    html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-watch .player-container.sticky-player,
                    html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-watch #player-container-id {
                        width: calc(100vw - clamp(300px, 31.5vw, 390px)) !important;
                        max-width: calc(100vw - clamp(300px, 31.5vw, 390px)) !important;
                        left: 0 !important;
                        right: auto !important;
                        top: 0 !important;
                    }
                    html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container {
                        position: fixed !important;
                        top: 0 !important;
                        right: 0 !important;
                        bottom: 0 !important;
                        left: auto !important;
                        width: clamp(300px, 31.5vw, 390px) !important;
                        margin: 0 !important;
                        padding: 8px 14px 28px 14px !important;
                        border: none !important;
                        border-radius: 0 !important;
                        background: #000000 !important;
                        overflow-y: auto !important;
                        -webkit-overflow-scrolling: touch !important;
                        z-index: 20 !important;
                    }
                }
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) #related,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytd-watch-next-secondary-results-renderer {
                    border: none !important;
                    border-radius: 0 !important;
                    background: #000000 !important;
                }
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container ytm-media-item {
                    display: flex !important;
                    flex-direction: column !important;
                    margin-bottom: 18px !important;
                    gap: 8px !important;
                }
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container ytm-media-item .media-item-thumbnail-container,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container yt-thumbnail-view-model,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container ytm-thumbnail-cover {
                    width: 100% !important;
                    aspect-ratio: 16 / 9 !important;
                    border-radius: 12px !important;
                    overflow: hidden !important;
                }
                /* Hide all player overlay icons unless explicitly toggled by tapping the video */
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .ytp-chrome-top {
                    display: none !important;
                    opacity: 0 !important;
                    pointer-events: none !important;
                }
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode):not(.tubepad-controls-visible) #movie_player .ytp-chrome-bottom,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode):not(.tubepad-controls-visible) #movie_player .ytp-gradient-top,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode):not(.tubepad-controls-visible) #movie_player .ytp-gradient-bottom,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode):not(.tubepad-controls-visible) #movie_player .ytp-pause-overlay,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode):not(.tubepad-controls-visible) #movie_player .ytp-cued-thumbnail-overlay,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode):not(.tubepad-controls-visible) .player-controls-content,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode):not(.tubepad-controls-visible) ytm-custom-control,
                html.tubepad-player-mode:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode):not(.tubepad-controls-visible) .ytm-player-controls-background {
                    opacity: 0 !important;
                    pointer-events: none !important;
                }
            `;

            window.__tubepadControlsVisible = false;
            if (!window.__tubepadBgVisPatched) {
                window.__tubepadBgVisPatched = true;
                const shouldKeepVisible = () => {
                    if (window.__tubepadRole !== 'player' || window.__tubepadUserPaused) return false;
                    const v = document.querySelector('video.html5-main-video');
                    return Boolean(
                        (v && !v.paused && !v.ended) ||
                        Date.now() < (window.__tubepadKeepPlayingUntil || 0) ||
                        document.pictureInPictureElement ||
                        (v && v.webkitPresentationMode === 'picture-in-picture')
                    );
                };
                try {
                    const hiddenDesc = Object.getOwnPropertyDescriptor(Document.prototype, 'hidden') ||
                                       Object.getOwnPropertyDescriptor(document, 'hidden');
                    Object.defineProperty(document, 'hidden', {
                        configurable: true,
                        get: () => shouldKeepVisible() ? false : Boolean(hiddenDesc && hiddenDesc.get ? hiddenDesc.get.call(document) : false)
                    });
                    const visDesc = Object.getOwnPropertyDescriptor(Document.prototype, 'visibilityState') ||
                                    Object.getOwnPropertyDescriptor(document, 'visibilityState');
                    Object.defineProperty(document, 'visibilityState', {
                        configurable: true,
                        get: () => shouldKeepVisible() ? 'visible' : (visDesc && visDesc.get ? visDesc.get.call(document) : 'visible')
                    });
                } catch (_) {}

                ['visibilitychange', 'webkitvisibilitychange', 'pagehide'].forEach((evName) => {
                    document.addEventListener(evName, (evt) => {
                        if (shouldKeepVisible()) {
                            evt.stopImmediatePropagation();
                            if (typeof window.__tubepadPreservePlayback === 'function') {
                                window.__tubepadPreservePlayback(8000);
                            }
                        }
                    }, true);
                });
            }
            window.__tubepadSetControlsVisible = (visible) => {
                window.__tubepadControlsVisible = Boolean(visible);
                const root = document.documentElement;
                if (root) {
                    root.classList.toggle('tubepad-controls-visible', window.__tubepadControlsVisible);
                }
                const mp = document.getElementById('movie_player');
                if (mp) {
                    if (window.__tubepadControlsVisible) {
                        mp.classList.remove('ytp-autohide');
                    } else {
                        mp.classList.add('ytp-autohide');
                    }
                }
                try {
                    window.webkit?.messageHandlers?.tubePadBridge?.postMessage({
                        type: 'playerControlsVisibility',
                        visible: window.__tubepadControlsVisible
                    });
                } catch (_) {}
            };

            let lastObservedHref = location.href;
            let touchStartX = 0;
            let touchStartY = 0;
            let lastTouchToggleAt = 0;

            const isInteractivePlayerChild = (target) => {
                if (!target || typeof target.closest !== 'function') return false;
                return Boolean(target.closest(
                    '.ytp-chrome-bottom, .ytp-progress-bar, .ytp-settings-menu, .ytp-popup, button, a, input, [role="slider"], ytm-slim-video-metadata-section-renderer, .related-items-container'
                ));
            };

            const isInsideVideoPlayer = (target) => {
                if (!target || typeof target.closest !== 'function') return false;
                return Boolean(target.closest('#movie_player, #player-container-id, .player-container, .html5-video-player'));
            };

            const handlePlayerTap = (target) => {
                if (window.__tubepadRole !== 'player') return;
                const root = document.documentElement;
                if (!root || root.classList.contains('tubepad-miniplayer-mode') || root.classList.contains('tubepad-pip-mode')) return;
                if (!isInsideVideoPlayer(target) || isInteractivePlayerChild(target)) return;
                window.__tubepadSetControlsVisible(!window.__tubepadControlsVisible);
            };

            document.addEventListener('touchstart', (e) => {
                if (e.touches && e.touches.length === 1) {
                    touchStartX = e.touches[0].clientX;
                    touchStartY = e.touches[0].clientY;
                }
            }, { passive: true, capture: true });

            document.addEventListener('touchend', (e) => {
                if (!e.changedTouches || e.changedTouches.length !== 1) return;
                const dx = Math.abs(e.changedTouches[0].clientX - touchStartX);
                const dy = Math.abs(e.changedTouches[0].clientY - touchStartY);
                if (dx < 12 && dy < 12 && isInsideVideoPlayer(e.target) && !isInteractivePlayerChild(e.target)) {
                    lastTouchToggleAt = Date.now();
                    handlePlayerTap(e.target);
                }
            }, { passive: true, capture: true });

            document.addEventListener('click', (e) => {
                if (Date.now() - lastTouchToggleAt < 450) return;
                handlePlayerTap(e.target);
            }, { passive: true, capture: true });

            const enforce = () => {
                if (location.href !== lastObservedHref) {
                    lastObservedHref = location.href;
                    if (window.__tubepadRole === 'player') {
                        window.__tubepadSetControlsVisible(false);
                    }
                }
                const v = document.querySelector('video.html5-main-video');
                if (v) {
                    if (!v.playsInline) v.playsInline = true;
                    if (!v.hasAttribute('playsinline')) v.setAttribute('playsinline', '');
                    if (!v.hasAttribute('webkit-playsinline')) v.setAttribute('webkit-playsinline', '');
                    if (v.disablePictureInPicture) v.disablePictureInPicture = false;
                    if (v.hasAttribute('disablepictureinpicture')) v.removeAttribute('disablepictureinpicture');
                    if (v.hasAttribute('controlslist')) v.removeAttribute('controlslist');
                    if (!v.hasAttribute('autopictureinpicture')) v.setAttribute('autopictureinpicture', '');
                    if ('autoPictureInPicture' in v && !v.autoPictureInPicture) {
                        try { v.autoPictureInPicture = true; } catch (_) {}
                    }
                    // Ensure first-time loaded video renders composited frames even when audio starts early
                    if (window.__tubepadRole === 'player' && v.readyState >= 2 && v.videoWidth === 0) {
                        window.dispatchEvent(new Event('resize'));
                    }
                }
                const root = document.documentElement;
                if (!root) return;
                if (window.__tubepadRole === 'player') {
                    root.classList.remove('tubepad-browse-mode');
                    root.classList.add('tubepad-player-mode');
                    root.classList.toggle('tubepad-controls-visible', Boolean(window.__tubepadControlsVisible));
                    const mp = document.getElementById('movie_player');
                    if (mp && !window.__tubepadControlsVisible) {
                        mp.classList.add('ytp-autohide');
                    }
                } else {
                    root.classList.remove('tubepad-player-mode');
                    root.classList.remove('tubepad-controls-visible');
                }
                if (!document.getElementById('tubepad-ipados-scroll-fix')) {
                    const style = document.createElement('style');
                    style.id = 'tubepad-ipados-scroll-fix';
                    style.textContent = css;
                    (document.head || root).appendChild(style);
                }
                if (!root.classList.contains('tubepad-miniplayer-mode') && !root.classList.contains('tubepad-pip-mode')) {
                    if (root.style.overflow === 'hidden' || root.style.overflowY === 'hidden') {
                        root.style.overflow = '';
                        root.style.overflowY = 'visible';
                    }
                    if (document.body) {
                        if (document.body.style.overflow === 'hidden' || document.body.style.overflowY === 'hidden') {
                            document.body.style.overflow = '';
                            document.body.style.overflowY = 'visible';
                        }
                        if (document.body.style.position === 'fixed') {
                            document.body.style.position = 'static';
                        }
                    }
                }
            };

            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', enforce, { once: true });
            } else {
                enforce();
            }
            window.addEventListener('load', enforce);
            setInterval(enforce, 900);
        })();
        """
        return WKUserScript(
            source: js,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false,
            in: .page
        )
    }
    #endif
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

    #if os(iOS)
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        let role = (webView === browseWebView) ? "browse" : "player"
        webView.evaluateJavaScript("window.__tubepadRole = '\(role)';", completionHandler: nil)
        filterManager?.pushLiveDOMUpdate(to: webView)
        if webView === browseWebView {
            appState?.isBrowseReady = true
        } else if webView === playerWebView {
            appState?.isPlayerReady = true
        }
    }
    #endif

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
            #if os(iOS)
            playerWebView.setNeedsLayout()
            playerWebView.layoutIfNeeded()
            playerWebView.evaluateJavaScript(
                "window.dispatchEvent(new Event('resize')); if (window.__tubepadSetControlsVisible) window.__tubepadSetControlsVisible(false);",
                completionHandler: nil
            )
            #endif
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
                #if os(macOS)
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
                #elseif os(iOS)
                let popupWebView = WKWebView(frame: .zero, configuration: configuration)
                popupWebView.customUserAgent = TubePadCoreInfo.iPadSafariUserAgent
                popupWebView.navigationDelegate = self
                popupWebView.uiDelegate = self
                appState?.oauthPopupWebView = popupWebView
                return popupWebView
                #endif
            }
            loadBrowseURL(url)
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        #if os(macOS)
        if let popupWindow, popupWindow.contentView === webView {
            popupWindow.close()
            self.popupWindow = nil
        }
        #elseif os(iOS)
        if appState?.oauthPopupWebView === webView {
            appState?.oauthPopupWebView = nil
        }
        #endif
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

        #if os(iOS)
        case "playerControlsVisibility":
            if message.webView === playerWebView, let visible = payload["visible"] as? Bool {
                appState?.isPlayerControlsVisible = visible
            }
        #endif

        case "stateUpdate":
            if let isPlayerMessage = (message.webView === playerWebView) as Bool?, isPlayerMessage {
                let isPlaying = payload["isPlaying"] as? Bool ?? false
                let title = payload["videoTitle"] as? String ?? ""
                let channel = payload["channelName"] as? String ?? ""
                let activeVid = payload["videoID"] as? String ?? ""
                let elapsed = payload["currentTime"] as? Double ?? 0
                let duration = payload["duration"] as? Double ?? 0
                #if os(macOS)
                let isPiP = (payload["isPiP"] as? Bool ?? false) || pipController.isActive
                #else
                let isPiP = payload["isPiP"] as? Bool ?? false
                #endif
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
                    #if os(iOS)
                    if isPlaying {
                        Self.configureAudioSession()
                    }
                    #endif
                }
                #if os(iOS)
                if (isPlaying || videoWidth > 0 || !title.isEmpty) && appState?.isPlayerReady != true {
                    appState?.isPlayerReady = true
                }
                #endif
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
                    #if os(macOS)
                    if pipController.isActive {
                        pipController.updateVideoDimensions(width: videoWidth, height: videoHeight)
                    }
                    #endif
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
