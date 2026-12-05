import SwiftUI
import TubePadCore

/// Native SwiftUI settings dashboard for Brave's official YouTube adblock and distraction filters.
struct FilterSettingsView: View {
    @ObservedObject var filterManager: FilterListManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerCard
                coreProtectionSection
                youtubeAnnoyancesSection
                upstreamSourcesSection
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255))
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "shield.checkered")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(10)
                    .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Brave YouTube Filter Engine")
                        .font(.title2.weight(.bold))
                    Text("Powered by brave/adblock-lists & adblock-resources compiled into WKContentRuleList + .atDocumentStart scriptlets.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    Task { await filterManager.checkForUpdates(force: true) }
                } label: {
                    HStack(spacing: 6) {
                        if filterManager.isUpdating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(filterManager.isUpdating ? "Updating..." : "Update Lists")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(filterManager.isUpdating)
            }

            Divider()

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)],
                spacing: 14
            ) {
                StatPill(label: "Network Rules", value: "\(filterManager.stats.networkRuleCount)")
                StatPill(label: "Cosmetic Selectors", value: "\(filterManager.stats.cosmeticSelectorCount)")
                StatPill(label: "Scriptlets", value: "\(filterManager.stats.scriptletCount)")
                StatPill(label: "WebKit Shards", value: "\(filterManager.stats.compiledShardCount)")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last Updated")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(formattedLastUpdated)
                        .font(.caption.weight(.medium))
                }
            }

            if let error = filterManager.stats.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var coreProtectionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Core Ad & Privacy Protection")
                .font(.headline)

            FilterToggleRow(
                title: "Brave Default Adblock & Privacy Filters",
                subtitle: "Blocks pre-roll, mid-roll, masthead, and in-feed ads, telemetry (/api/stats/ads, doubleclick.net, googlesyndication.com), and strips adPlacements/playerAds from ytInitialPlayerResponse.",
                systemImage: "hand.raised.fill",
                tint: .red,
                isOn: $filterManager.preferences.coreAdsEnabled
            )
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var youtubeAnnoyancesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Brave YouTube Annoyances & Distractions Suite")
                .font(.headline)
            Text("Changes apply immediately to active YouTube pages without reloading.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            FilterToggleRow(
                title: "Block YouTube Shorts",
                subtitle: "Hides Shorts shelves, removes the Shorts sidebar tab, and redirects /shorts/ URLs to the standard /watch?v= player.",
                systemImage: "play.square.stack.fill",
                tint: .pink,
                isOn: $filterManager.preferences.blockShorts
            )

            Divider()

            FilterToggleRow(
                title: "Block YouTube Playables",
                subtitle: "Collapses Playables shelves and game cards across Home and Browse feeds.",
                systemImage: "gamecontroller.fill",
                tint: .purple,
                isOn: $filterManager.preferences.blockPlayables
            )

            Divider()

            FilterToggleRow(
                title: "Block Recommended Content & End-Screen Cards",
                subtitle: "Hides interactive end-screen video walls, card teasers, and watch-next recommendation clutter.",
                systemImage: "rectangle.on.rectangle.slash",
                tint: .blue,
                isOn: $filterManager.preferences.blockRecommendationsAndEndScreens
            )

            Divider()

            FilterToggleRow(
                title: "Block Auto-Dubbed Audio Tracks",
                subtitle: "Automatically forces the creator's original audio track whenever YouTube serves an AI auto-dubbed track.",
                systemImage: "waveform.and.mic",
                tint: .teal,
                isOn: $filterManager.preferences.blockAutoDubbedAudio
            )

            Divider()

            FilterToggleRow(
                title: "Block Members-Only Videos & Promotional Popups",
                subtitle: "Hides Members-Only cards, Premium upsell modals, Open-in-App banners, and cookie consent overlays.",
                systemImage: "star.slash.fill",
                tint: .orange,
                isOn: $filterManager.preferences.blockMembersOnlyAndPopups
            )

            Divider()

            FilterToggleRow(
                title: "Hide Video Thumbnails (Focus Mode)",
                subtitle: "Replaces video thumbnails with clean matte placeholders to browse strictly by title and channel.",
                systemImage: "eye.slash.fill",
                tint: .indigo,
                isOn: $filterManager.preferences.hideThumbnails
            )
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var upstreamSourcesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Configured Brave Filter Sources (7-Day Auto-Update)")
                .font(.headline)

            ForEach(FilterSourceDescriptor.braveOfficialSources) { source in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name)
                            .font(.subheadline.weight(.medium))
                        Text(source.remoteURL.absoluteString)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Text(source.category.rawValue.uppercased())
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.secondary.opacity(0.15), in: Capsule())
                }
                .padding(.vertical, 4)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var formattedLastUpdated: String {
        guard let date = filterManager.stats.lastUpdated else {
            return filterManager.stats.lastUpdateSource
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct FilterToggleRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(.switch)
    }
}

private struct StatPill: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
