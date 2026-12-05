import SwiftUI

/// Wraps the persistent `playerWebView` so it animates smoothly between full-bleed watch mode
/// and a docked bottom-right Mini-Player containing only the aligned YouTube video & YouTube controls.
struct PlayerDockableContainer: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var dragOffset: CGSize = .zero
    @State private var activeDragTranslation: CGSize = .zero
    #endif

    private var isMini: Bool {
        !appState.isViewingPlayer
    }

    private var containerBackgroundColor: Color {
        #if os(iOS)
        return (horizontalSizeClass == .regular && !isMini)
            ? Color.black
            : Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255)
        #else
        return Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255)
        #endif
    }

    private var videoAspectRatio: CGFloat {
        guard appState.activeVideoWidth > 0, appState.activeVideoHeight > 0 else {
            return 16.0 / 9.0
        }
        let raw = CGFloat(appState.activeVideoWidth) / CGFloat(appState.activeVideoHeight)
        return max(0.75, min(2.4, raw))
    }

    var body: some View {
        GeometryReader { geo in
            let miniWidth: CGFloat = min(420, max(280, geo.size.width * 0.34))
            let miniHeight: CGFloat = round(miniWidth / videoAspectRatio)
            #if os(iOS)
            let isIPadSplitWatch = (horizontalSizeClass == .regular && !isMini && geo.size.width >= 820)
            let rightRailWidth: CGFloat = isIPadSplitWatch ? min(390, max(300, geo.size.width * 0.315)) : 0
            let videoColumnWidth: CGFloat = geo.size.width - rightRailWidth
            #endif

            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 0) {
                    #if os(iOS)
                    if !isMini && horizontalSizeClass == .compact {
                        IOSPlayerControlStrip(appState: appState, webSession: webSession)
                    }
                    #endif

                    ZStack(alignment: .topTrailing) {
                        ZStack {
                            #if os(iOS)
                            (horizontalSizeClass == .regular && !isMini ? Color.black : appState.themePreference.canvasColor)
                            if !isMini && horizontalSizeClass == .compact && appState.ambientModeEnabled {
                                RadialGradient(
                                    colors: [Color.red.opacity(0.16), Color.purple.opacity(0.08), Color.clear],
                                    center: .top,
                                    startRadius: 20,
                                    endRadius: 360
                                )
                                .allowsHitTesting(false)
                            }
                            #else
                            Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255)
                            #endif
                            #if os(macOS)
                            WebViewContainer(
                                webView: webSession.playerWebView,
                                isExternallyHosted: appState.isPiPActive
                            )
                            .opacity(appState.isPlayerReady ? 1 : 0)

                            if !appState.isPlayerReady {
                                ProgressView()
                                    .controlSize(.regular)
                                    .tint(.white.opacity(0.75))
                            }
                            #elseif os(iOS)
                            WebViewContainer(
                                webView: webSession.playerWebView,
                                isExternallyHosted: false,
                                isHiddenInContainer: false,
                                isInteractionEnabled: appState.hasActiveVideo
                            )

                            if appState.hasActiveVideo && !appState.isPlayerReady && !appState.isPlaying {
                                ProgressView()
                                    .controlSize(.regular)
                                    .tint(.white.opacity(0.75))
                                    .allowsHitTesting(false)
                            }

                            if !isMini && appState.isPlayerLocked {
                                Color.black.opacity(0.001)
                                    .overlay(alignment: .bottom) {
                                        Button {
                                            appState.triggerHaptic(.medium)
                                            appState.isPlayerLocked = false
                                        } label: {
                                            Label("Screen Locked — Tap to Unlock", systemImage: "lock.fill")
                                                .font(.subheadline.weight(.semibold))
                                                .padding(.horizontal, 16)
                                                .padding(.vertical, 10)
                                                .background(.ultraThinMaterial, in: Capsule())
                                                .foregroundStyle(.white)
                                        }
                                        .padding(.bottom, 32)
                                    }
                            }
                            #endif
                        }

                        #if os(iOS)
                        if isMini {
                            HStack(spacing: 8) {
                                Button {
                                    webSession.expandMiniPlayer()
                                } label: {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 30, height: 30)
                                        .background(.ultraThinMaterial, in: Circle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    webSession.dismissMiniPlayer()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 30, height: 30)
                                        .background(.ultraThinMaterial, in: Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(8)
                        } else if horizontalSizeClass == .regular && !appState.isPlayerLocked {
                            HStack(spacing: 0) {
                                // Top-left Mini-Player chevron matching the official YouTube iPad player overlay
                                Button {
                                    appState.triggerHaptic(.light)
                                    webSession.dockMiniPlayer()
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 34, height: 34)
                                        .background(Color.black.opacity(0.42), in: Circle())
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                // Top-right playback / Cast / CC / Shield / Gear strip over the video frame
                                HStack(spacing: 12) {
                                    Button {
                                        appState.triggerHaptic(.light)
                                        webSession.togglePiP()
                                    } label: {
                                        Image(systemName: appState.isPiPActive ? "pip.exit" : "pip.enter")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(appState.isPiPActive ? .orange : .white)
                                            .frame(width: 32, height: 32)
                                            .background(Color.black.opacity(0.42), in: Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    AirPlayPickerButton(tintColor: .white)
                                        .frame(width: 32, height: 32)
                                        .background(Color.black.opacity(0.42), in: Circle())

                                    Button {
                                        appState.triggerHaptic(.light)
                                        webSession.toggleCaptions()
                                    } label: {
                                        Image(systemName: appState.captionsEnabled ? "captions.bubble.fill" : "captions.bubble")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(appState.captionsEnabled ? .white : .white.opacity(0.88))
                                            .frame(width: 32, height: 32)
                                            .background(
                                                appState.captionsEnabled ? Color.white.opacity(0.24) : Color.black.opacity(0.42),
                                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            )
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        appState.triggerHaptic(.light)
                                        appState.isBraveShieldSheetPresented = true
                                    } label: {
                                        Image(systemName: "shield.checkered")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.orange)
                                            .frame(width: 32, height: 32)
                                            .background(Color.black.opacity(0.42), in: Circle())
                                    }
                                    .buttonStyle(.plain)

                                    Menu {
                                        Menu("Playback Speed (\(String(format: "%gx", appState.playbackSpeed)))") {
                                            ForEach([0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { rate in
                                                Button {
                                                    webSession.setPlaybackSpeed(rate)
                                                } label: {
                                                    if abs(appState.playbackSpeed - rate) < 0.01 {
                                                        Label(String(format: "%gx", rate), systemImage: "checkmark")
                                                    } else {
                                                        Text(String(format: "%gx", rate))
                                                    }
                                                }
                                            }
                                        }

                                        Button {
                                            webSession.seekPlayer(by: -appState.doubleTapSeekSeconds)
                                        } label: {
                                            Label("Rewind \(Int(appState.doubleTapSeekSeconds))s", systemImage: "gobackward")
                                        }

                                        Button {
                                            webSession.seekPlayer(by: appState.doubleTapSeekSeconds)
                                        } label: {
                                            Label("Forward \(Int(appState.doubleTapSeekSeconds))s", systemImage: "goforward")
                                        }

                                        Button {
                                            appState.triggerHaptic(.medium)
                                            appState.isPlayerLocked = true
                                        } label: {
                                            Label("Lock Screen", systemImage: "lock.fill")
                                        }

                                        Button {
                                            webSession.toggleStatsForNerds()
                                        } label: {
                                            Label("Stats for Nerds", systemImage: "chart.bar.xaxis")
                                        }

                                        Divider()

                                        Button(role: .destructive) {
                                            webSession.dismissMiniPlayer()
                                        } label: {
                                            Label("Close Player", systemImage: "xmark.circle")
                                        }
                                    } label: {
                                        Image(systemName: "gearshape")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .frame(width: 32, height: 32)
                                            .background(Color.black.opacity(0.42), in: Circle())
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 10)
                            .frame(width: videoColumnWidth, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .opacity(appState.isPlayerControlsVisible ? 1 : 0)
                            .allowsHitTesting(appState.isPlayerControlsVisible)
                            .animation(.easeInOut(duration: 0.16), value: appState.isPlayerControlsVisible)
                        }
                        #endif
                    }
                }
                .frame(
                    width: isMini ? miniWidth : geo.size.width,
                    height: isMini ? miniHeight : geo.size.height
                )
                .background(containerBackgroundColor)
                .clipShape(RoundedRectangle(cornerRadius: isMini ? 16 : 0, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: isMini ? 16 : 0, style: .continuous)
                        .strokeBorder(.white.opacity(isMini ? 0.18 : 0), lineWidth: 1)
                )
                .shadow(color: .black.opacity(isMini ? 0.38 : 0), radius: 22, x: 0, y: 12)
                .padding(isMini ? 20 : 0)
                #if os(iOS)
                .offset(
                    x: isMini ? (dragOffset.width + activeDragTranslation.width) : 0,
                    y: isMini ? (dragOffset.height + activeDragTranslation.height) : 0
                )
                .modifier(
                    MiniPlayerTouchGestureModifier(
                        isEnabled: isMini,
                        activeDragTranslation: $activeDragTranslation,
                        onExpand: { webSession.expandMiniPlayer() },
                        onDragEnded: { predictedEnd in
                            let maxXOffset: CGFloat = 0
                            let minXOffset = -(max(0, geo.size.width - miniWidth - 40))
                            let maxYOffset: CGFloat = 0
                            let minYOffset = -(max(0, geo.size.height - miniHeight - 40))

                            let projectedX = dragOffset.width + predictedEnd.width
                            let projectedY = dragOffset.height + predictedEnd.height

                            let snapX = (abs(projectedX - minXOffset) < abs(projectedX - maxXOffset)) ? minXOffset : maxXOffset
                            let snapY = (abs(projectedY - minYOffset) < abs(projectedY - maxYOffset)) ? minYOffset : maxYOffset

                            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                dragOffset = CGSize(width: snapX, height: snapY)
                            }
                        }
                    )
                )
                #endif
                #if os(macOS)
                .animation(.spring(response: 0.32, dampingFraction: 0.86), value: appState.isViewingPlayer)
                #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        #if os(macOS)
        .opacity(appState.hasActiveVideo && !appState.isPiPActive ? 1 : 0)
        .allowsHitTesting(appState.hasActiveVideo && !appState.isPiPActive)
        #elseif os(iOS)
        .opacity((appState.hasActiveVideo && !(horizontalSizeClass == .compact && isMini)) ? 1 : 0)
        .allowsHitTesting(appState.hasActiveVideo && !(horizontalSizeClass == .compact && isMini))
        #endif
    }
}

#if os(iOS)
private struct MiniPlayerTouchGestureModifier: ViewModifier {
    let isEnabled: Bool
    @Binding var activeDragTranslation: CGSize
    let onExpand: () -> Void
    let onDragEnded: (CGSize) -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .onTapGesture(count: 2) {
                    onExpand()
                }
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            activeDragTranslation = value.translation
                        }
                        .onEnded { value in
                            activeDragTranslation = .zero
                            onDragEnded(value.predictedEndTranslation)
                        }
                )
        } else {
            content
        }
    }
}
#endif
