import SwiftUI
import TubePadCore

/// Collapsible iPad-style translucent left sidebar for TubePad.
struct SidebarView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager
    @ObservedObject var filterManager: FilterListManager

    @State private var isTopicsExpanded: Bool = true
    @State private var isChannelsExpanded: Bool = true
    @State private var isPlaylistsExpanded: Bool = true

    private var visiblePrimaryTabs: [SidebarTab] {
        SidebarTab.allCases.filter { tab in
            if tab == .filterSettings { return false }
            if tab == .shorts && filterManager.preferences.blockShorts { return false }
            return true
        }
    }

    var body: some View {
        ZStack {
            SidebarBackdropView()
                .ignoresSafeArea()

            List {
                Section {
                    ForEach(visiblePrimaryTabs) { tab in
                        SidebarTabButton(
                            title: tab.title,
                            systemImage: tab.systemImage,
                            isSelected: appState.selectedTab == tab && !appState.isViewingPlayer
                        ) {
                            appState.selectTab(tab, webSession: webSession)
                        }
                    }
                } header: {
                    Text("YouTube")
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                Section {
                    DisclosureGroup(isExpanded: $isTopicsExpanded) {
                        ForEach(appState.topicTags) { tag in
                            SidebarTabButton(
                                title: tag.title,
                                systemImage: tag.systemImage,
                                isSelected: appState.selectedTab == .home &&
                                    !appState.isViewingPlayer &&
                                    appState.selectedTopicTag.caseInsensitiveCompare(tag.title) == .orderedSame
                            ) {
                                appState.selectTopicTag(tag, webSession: webSession)
                            }
                        }
                    } label: {
                        Label("Tags & Topics", systemImage: "line.3.horizontal.decrease.circle")
                            .font(.subheadline.weight(.semibold))
                    }
                }

                Section {
                    DisclosureGroup(isExpanded: $isChannelsExpanded) {
                        if appState.subscribedChannels.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Sign in with Google to sync your subscribed channels.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button("Sign In to YouTube") {
                                    webSession.openGoogleSignIn()
                                }
                                #if os(macOS)
                                .buttonStyle(.link)
                                #else
                                .buttonStyle(.borderless)
                                #endif
                                .font(.caption.weight(.medium))
                            }
                            .padding(.vertical, 4)
                        } else {
                            ForEach(appState.subscribedChannels) { channel in
                                Button {
                                    appState.openSidebarLink(channel, webSession: webSession)
                                } label: {
                                    Label(channel.title, systemImage: "person.crop.circle")
                                        .lineLimit(1)
                                }
                                .buttonStyle(.plain)
                                .padding(.vertical, 2)
                            }
                        }
                    } label: {
                        Label("Subscriptions", systemImage: "dot.radiowaves.left.and.right")
                            .font(.subheadline.weight(.semibold))
                    }

                    DisclosureGroup(isExpanded: $isPlaylistsExpanded) {
                        ForEach(appState.playlists) { playlist in
                            Button {
                                appState.openSidebarLink(playlist, webSession: webSession)
                            } label: {
                                Label(playlist.title, systemImage: iconForPlaylist(playlist.title))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, 2)
                        }
                    } label: {
                        Label("Playlists", systemImage: "music.note.list")
                            .font(.subheadline.weight(.semibold))
                    }
                } header: {
                    Text("Library")
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                #if os(iOS)
                Section {
                    ForEach(YouTubeExploreDestination.allCases) { destination in
                        SidebarTabButton(
                            title: destination.rawValue,
                            systemImage: destination.systemImage,
                            isSelected: appState.activeExploreDestination == destination && !appState.isViewingPlayer
                        ) {
                            appState.openExplore(destination, webSession: webSession)
                        }
                    }
                } header: {
                    Text("Explore")
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                #endif

                Section {
                    Button {
                        appState.selectTab(.filterSettings, webSession: webSession)
                    } label: {
                        HStack {
                            Label("Filter Settings", systemImage: SidebarTab.filterSettings.systemImage)
                                .font(.body.weight(appState.selectedTab == .filterSettings ? .semibold : .regular))
                            Spacer()
                            if filterManager.preferences.coreAdsEnabled {
                                Text("\(max(1, filterManager.stats.networkRuleCount + filterManager.stats.cosmeticSelectorCount))")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.green.opacity(0.2), in: Capsule())
                                    .foregroundStyle(.green)
                            } else {
                                Text("OFF")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.orange.opacity(0.2), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(appState.selectedTab == .filterSettings ? Color.accentColor.opacity(0.18) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)

                    #if os(iOS)
                    Toggle(isOn: Binding(
                        get: { appState.isIncognito },
                        set: { webSession.toggleIncognito($0) }
                    )) {
                        Label("Incognito Mode", systemImage: "eyeglasses")
                            .font(.subheadline)
                    }
                    #endif
                } header: {
                    Text("Brave Shield")
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
        .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 300)
    }

    private func iconForPlaylist(_ title: String) -> String {
        switch title.lowercased() {
        case "watch later": return "clock"
        case "liked videos": return "hand.thumbsup"
        case "history": return "clock.arrow.circlepath"
        default: return "list.bullet.rectangle"
        }
    }
}

private struct SidebarTabButton: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                Spacer()
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
