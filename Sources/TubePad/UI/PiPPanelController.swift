#if os(macOS)
import AppKit
import SwiftUI
import WebKit

/// Native macOS floating Liquid Glass Picture-in-Picture panel that auto-sizes to the
/// playing video's aspect ratio, eliminates black bars, and reveals only 5 controls on hover.
@MainActor
final class PiPPanelController: NSObject {
    private var panel: NSPanel?
    private var rootTrackingView: PiPTrackingContainerView?
    private var webViewSlot: NSView?
    private var controlsContainer: NSView?
    private var lastVideoAspectSize: NSSize = NSSize(width: 16, height: 9)
    private var lastCustomWidth: CGFloat?
    private(set) var isActive: Bool = false

    func enterPiP(
        webSession: WebSessionManager,
        appState: AppState,
        keepPlaying: Bool = true
    ) {
        guard appState.hasActiveVideo else { return }

        if keepPlaying {
            webSession.preservePlayerPlayback(durationMs: 4500)
        }

        webSession.setPiPWebMode(true)
        let panel = ensurePanel(webSession: webSession, appState: appState)
        controlsContainer?.alphaValue = 0
        panel.orderFrontRegardless()

        if let slot = webViewSlot, webSession.playerWebView.superview !== slot {
            attach(webSession.playerWebView, to: slot)
        }

        isActive = true
        appState.isPiPActive = true

        if appState.activeVideoWidth > 0 && appState.activeVideoHeight > 0 {
            updateVideoDimensions(width: appState.activeVideoWidth, height: appState.activeVideoHeight)
        } else {
            // Query live metadata in case videoWidth/Height wasn't synced yet
            webSession.fetchActiveVideoDimensions { [weak self] w, h in
                guard let self, self.isActive, w > 0, h > 0 else { return }
                appState.activeVideoWidth = w
                appState.activeVideoHeight = h
                self.updateVideoDimensions(width: w, height: h)
            }
        }

        if keepPlaying {
            for delay in [0.05, 0.25, 0.65] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak webSession] in
                    webSession?.preservePlayerPlayback(durationMs: 3500)
                }
            }
        }
    }

    func exitPiP(
        webSession: WebSessionManager,
        appState: AppState,
        restoreMainWindow: Bool,
        expandPlayerInWindow: Bool = false,
        keepPlaying: Bool
    ) {
        guard isActive else { return }

        if let frame = panel?.frame {
            lastCustomWidth = frame.width
        }

        if keepPlaying {
            webSession.preservePlayerPlayback(durationMs: 3000)
        }

        webSession.setPiPWebMode(false)
        isActive = false
        appState.isPiPActive = false
        controlsContainer?.alphaValue = 0
        panel?.orderOut(nil)

        if restoreMainWindow, let mainWindow = webSession.mainWindow {
            if mainWindow.isMiniaturized {
                mainWindow.deminiaturize(nil)
            }
            mainWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        if expandPlayerInWindow {
            appState.isViewingPlayer = true
            if appState.selectedTab == .filterSettings {
                appState.selectedTab = .home
            }
        }

        if !keepPlaying {
            webSession.pausePlayer()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak webSession] in
                webSession?.preservePlayerPlayback(durationMs: 2500)
            }
        }
    }

    func togglePiP(webSession: WebSessionManager, appState: AppState) {
        if isActive {
            exitPiP(
                webSession: webSession,
                appState: appState,
                restoreMainWindow: true,
                expandPlayerInWindow: true,
                keepPlaying: appState.isPlaying
            )
        } else {
            enterPiP(
                webSession: webSession,
                appState: appState,
                keepPlaying: appState.isPlaying
            )
        }
    }

    /// Resizes the PiP panel cleanly to match the exact aspect ratio of the playing video.
    func updateVideoDimensions(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        let aspect = NSSize(width: width, height: height)
        if lastVideoAspectSize == aspect && panel != nil {
            return
        }
        lastVideoAspectSize = aspect

        guard let panel else { return }
        let ratio = CGFloat(width) / CGFloat(height)
        let targetSize = computeTargetSize(forAspectRatio: ratio, preferredWidth: lastCustomWidth)

        panel.contentAspectRatio = aspect
        var newFrame = panel.frame
        let oldMaxX = newFrame.maxX
        let oldMinY = newFrame.minY
        newFrame.size = targetSize
        newFrame.origin.x = oldMaxX - targetSize.width
        newFrame.origin.y = oldMinY

        // Clamp within visible screen bounds
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            newFrame.origin.x = max(visible.minX + 12, min(newFrame.origin.x, visible.maxX - targetSize.width - 12))
            newFrame.origin.y = max(visible.minY + 12, min(newFrame.origin.y, visible.maxY - targetSize.height - 12))
        }

        panel.setFrame(newFrame, display: true, animate: true)
    }

    // MARK: - Panel Construction

    private func ensurePanel(webSession: WebSessionManager, appState: AppState) -> NSPanel {
        if let existing = panel {
            return existing
        }

        let ratio = lastVideoAspectSize.width / max(1, lastVideoAspectSize.height)
        let initialSize = computeTargetSize(forAspectRatio: ratio, preferredWidth: lastCustomWidth)

        let initialRect: NSRect
        if let visible = NSScreen.main?.visibleFrame {
            initialRect = NSRect(
                x: visible.maxX - initialSize.width - 24,
                y: visible.minY + 24,
                width: initialSize.width,
                height: initialSize.height
            )
        } else {
            initialRect = NSRect(x: 900, y: 120, width: initialSize.width, height: initialSize.height)
        }

        let newPanel = NSPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        newPanel.isMovableByWindowBackground = true
        newPanel.hasShadow = true
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.contentAspectRatio = lastVideoAspectSize
        newPanel.minSize = NSSize(width: 220, height: 140)
        newPanel.maxSize = NSSize(width: 960, height: 960)

        let trackingRoot = PiPTrackingContainerView(frame: NSRect(origin: .zero, size: initialSize))
        trackingRoot.wantsLayer = true
        trackingRoot.layer?.cornerRadius = 18
        trackingRoot.layer?.masksToBounds = true

        // Outer Liquid Glass container
        let glassFrame = makeLiquidGlassContainer(cornerRadius: 18, style: .clear)
        glassFrame.translatesAutoresizingMaskIntoConstraints = false

        let videoClipContainer = NSView()
        videoClipContainer.wantsLayer = true
        videoClipContainer.layer?.cornerRadius = 16
        videoClipContainer.layer?.masksToBounds = true
        videoClipContainer.translatesAutoresizingMaskIntoConstraints = false

        let slot = NSView()
        slot.translatesAutoresizingMaskIntoConstraints = false

        // Drag overlay lets user drag anywhere on the video to reposition PiP, or double-click to expand
        let dragOverlay = PiPWindowDragView()
        dragOverlay.onDoubleClick = { [weak self, weak webSession, weak appState] in
            guard let self, let webSession, let appState else { return }
            self.exitPiP(
                webSession: webSession,
                appState: appState,
                restoreMainWindow: true,
                expandPlayerInWindow: true,
                keepPlaying: appState.isPlaying
            )
        }
        dragOverlay.translatesAutoresizingMaskIntoConstraints = false

        // Hover-only 5-button Liquid Glass control pill
        let controlsPill = makeHoverControlsPill(webSession: webSession, appState: appState)
        controlsPill.translatesAutoresizingMaskIntoConstraints = false
        controlsPill.alphaValue = 0
        controlsPill.isHidden = true

        videoClipContainer.addSubview(slot)
        videoClipContainer.addSubview(dragOverlay)
        videoClipContainer.addSubview(controlsPill)

        trackingRoot.addSubview(glassFrame)
        trackingRoot.addSubview(videoClipContainer)

        NSLayoutConstraint.activate([
            glassFrame.leadingAnchor.constraint(equalTo: trackingRoot.leadingAnchor),
            glassFrame.trailingAnchor.constraint(equalTo: trackingRoot.trailingAnchor),
            glassFrame.topAnchor.constraint(equalTo: trackingRoot.topAnchor),
            glassFrame.bottomAnchor.constraint(equalTo: trackingRoot.bottomAnchor),

            videoClipContainer.leadingAnchor.constraint(equalTo: trackingRoot.leadingAnchor, constant: 2),
            videoClipContainer.trailingAnchor.constraint(equalTo: trackingRoot.trailingAnchor, constant: -2),
            videoClipContainer.topAnchor.constraint(equalTo: trackingRoot.topAnchor, constant: 2),
            videoClipContainer.bottomAnchor.constraint(equalTo: trackingRoot.bottomAnchor, constant: -2),

            slot.leadingAnchor.constraint(equalTo: videoClipContainer.leadingAnchor),
            slot.trailingAnchor.constraint(equalTo: videoClipContainer.trailingAnchor),
            slot.topAnchor.constraint(equalTo: videoClipContainer.topAnchor),
            slot.bottomAnchor.constraint(equalTo: videoClipContainer.bottomAnchor),

            dragOverlay.leadingAnchor.constraint(equalTo: videoClipContainer.leadingAnchor),
            dragOverlay.trailingAnchor.constraint(equalTo: videoClipContainer.trailingAnchor),
            dragOverlay.topAnchor.constraint(equalTo: videoClipContainer.topAnchor),
            dragOverlay.bottomAnchor.constraint(equalTo: videoClipContainer.bottomAnchor),

            controlsPill.centerXAnchor.constraint(equalTo: videoClipContainer.centerXAnchor),
            controlsPill.bottomAnchor.constraint(equalTo: videoClipContainer.bottomAnchor, constant: -14),
            controlsPill.heightAnchor.constraint(equalToConstant: 42)
        ])

        trackingRoot.onHoverChanged = { [weak controlsPill] isHovering in
            guard let controlsPill else { return }
            if isHovering {
                controlsPill.isHidden = false
            }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = isHovering ? 0.16 : 0.20
                ctx.allowsImplicitAnimation = true
                controlsPill.animator().alphaValue = isHovering ? 1.0 : 0.0
            }, completionHandler: {
                Task { @MainActor in
                    if controlsPill.alphaValue <= 0.01 {
                        controlsPill.isHidden = true
                    }
                }
            })
        }

        newPanel.contentView = trackingRoot
        self.panel = newPanel
        self.rootTrackingView = trackingRoot
        self.webViewSlot = slot
        self.controlsContainer = controlsPill
        return newPanel
    }

    private func makeHoverControlsPill(
        webSession: WebSessionManager,
        appState: AppState
    ) -> NSView {
        let hostingView = NSHostingView(
            rootView: PiPHoverControlsPill(
                appState: appState,
                onBack: { [weak webSession] in
                    webSession?.seekPlayer(by: -10)
                },
                onTogglePlayPause: { [weak webSession] in
                    webSession?.togglePlayPause()
                },
                onForward: { [weak webSession] in
                    webSession?.seekPlayer(by: 10)
                },
                onMaximize: { [weak self, weak webSession, weak appState] in
                    guard let self, let webSession, let appState else { return }
                    self.exitPiP(
                        webSession: webSession,
                        appState: appState,
                        restoreMainWindow: true,
                        expandPlayerInWindow: true,
                        keepPlaying: appState.isPlaying
                    )
                },
                onClose: { [weak self, weak webSession, weak appState] in
                    guard let self, let webSession, let appState else { return }
                    self.exitPiP(
                        webSession: webSession,
                        appState: appState,
                        restoreMainWindow: false,
                        expandPlayerInWindow: false,
                        keepPlaying: false
                    )
                }
            )
        )
        hostingView.translatesAutoresizingMaskIntoConstraints = false

        let pillGlass = makeLiquidGlassContainer(cornerRadius: 21, style: .regular, interactive: true)
        pillGlass.translatesAutoresizingMaskIntoConstraints = false
        if #available(macOS 26.0, *), let glass = pillGlass as? NSGlassEffectView {
            glass.contentView = hostingView
        } else {
            pillGlass.addSubview(hostingView)
            NSLayoutConstraint.activate([
                hostingView.leadingAnchor.constraint(equalTo: pillGlass.leadingAnchor),
                hostingView.trailingAnchor.constraint(equalTo: pillGlass.trailingAnchor),
                hostingView.topAnchor.constraint(equalTo: pillGlass.topAnchor),
                hostingView.bottomAnchor.constraint(equalTo: pillGlass.bottomAnchor)
            ])
        }
        return pillGlass
    }

    private func makeLiquidGlassContainer(
        cornerRadius: CGFloat,
        style: LiquidGlassStyle,
        interactive: Bool = false
    ) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.style = (style == .clear) ? .clear : .regular
            if #available(macOS 27.0, *), interactive {
                glass.effectIsInteractive = true
            }
            return glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .hudWindow
            blur.blendingMode = .withinWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = cornerRadius
            blur.layer?.masksToBounds = true
            blur.layer?.borderWidth = 1
            blur.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
            return blur
        }
    }

    private enum LiquidGlassStyle {
        case clear
        case regular
    }

    private func computeTargetSize(forAspectRatio ratio: CGFloat, preferredWidth: CGFloat?) -> NSSize {
        let safeRatio = max(0.35, min(3.0, ratio))
        if let preferredWidth, preferredWidth >= 240, safeRatio >= 1.0 {
            let w = min(720, preferredWidth)
            return NSSize(width: round(w), height: round(w / safeRatio))
        }
        if safeRatio >= 1.0 {
            let w: CGFloat = 440
            return NSSize(width: w, height: round(w / safeRatio))
        } else {
            // Portrait / vertical video sizes cleanly without dwarfing
            let h: CGFloat = 440
            return NSSize(width: round(h * safeRatio), height: h)
        }
    }

    private func attach(_ webView: WKWebView, to container: NSView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}

/// Tracks cursor enter/exit reliably over `WKWebView` even when the floating PiP panel is inactive.
private final class PiPTrackingContainerView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChanged?(false)
    }
}

/// Enables dragging the borderless Liquid Glass PiP window from anywhere over the video surface,
/// and supports double-clicking to return/expand the video back into the main window.
private final class PiPWindowDragView: NSView {
    var onDoubleClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        window?.performDrag(with: event)
    }
}

/// Hover-only Liquid Glass control bar containing exclusively: Back, Pause/Play, Forward, Maximize, and Close.
private struct PiPHoverControlsPill: View {
    @ObservedObject var appState: AppState
    let onBack: () -> Void
    let onTogglePlayPause: () -> Void
    let onForward: () -> Void
    let onMaximize: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onBack) {
                Image(systemName: "gobackward.10")
                    .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("Back 10s")

            Button(action: onTogglePlayPause) {
                Image(systemName: appState.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .bold))
            }
            .buttonStyle(.plain)
            .help(appState.isPlaying ? "Pause" : "Play")

            Button(action: onForward) {
                Image(systemName: "goforward.10")
                    .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("Forward 10s")

            Divider()
                .frame(height: 16)
                .opacity(0.35)

            Button(action: onMaximize) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("Maximize to Window")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("Close PiP")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 42)
    }
}
#endif
