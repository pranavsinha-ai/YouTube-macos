import SwiftUI

/// Wraps the persistent `playerWebView` so it animates smoothly between full-bleed watch mode
/// and a docked bottom-right Mini-Player containing only the aligned YouTube video & YouTube controls.
struct PlayerDockableContainer: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager

    private var isMini: Bool {
        !appState.isViewingPlayer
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
            let miniWidth: CGFloat = min(420, max(320, geo.size.width * 0.32))
            let miniHeight: CGFloat = round(miniWidth / videoAspectRatio)

            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255)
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
                }
                .frame(
                    width: isMini ? miniWidth : geo.size.width,
                    height: isMini ? miniHeight : geo.size.height
                )
                .background(Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255))
                .clipShape(RoundedRectangle(cornerRadius: isMini ? 16 : 0, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: isMini ? 16 : 0, style: .continuous)
                        .strokeBorder(.white.opacity(isMini ? 0.18 : 0), lineWidth: 1)
                )
                .shadow(color: .black.opacity(isMini ? 0.38 : 0), radius: 22, x: 0, y: 12)
                .padding(isMini ? 20 : 0)
                .animation(.spring(response: 0.32, dampingFraction: 0.86), value: appState.isViewingPlayer)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .opacity(appState.hasActiveVideo && !appState.isPiPActive ? 1 : 0)
        .allowsHitTesting(appState.hasActiveVideo && !appState.isPiPActive)
    }
}
