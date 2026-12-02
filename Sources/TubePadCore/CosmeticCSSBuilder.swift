import Foundation

/// Builds dynamic cosmetic CSS rules for YouTube ads, distractions, and iPad-style adaptive layout.
public enum CosmeticCSSBuilder {
    /// Generates consolidated cosmetic hiding CSS for the active preferences and parsed Brave cosmetic rules.
    public static func buildCosmeticCSS(
        preferences: FilterPreferences,
        parsedCosmeticRules: [AdblockCosmeticRule] = [],
        host: String = "www.youtube.com"
    ) -> String {
        var selectors: [String] = []

        if preferences.coreAdsEnabled {
            selectors.append(contentsOf: coreAdSelectors)
        }
        if preferences.blockShorts {
            selectors.append(contentsOf: shortsSelectors)
        }
        if preferences.blockPlayables {
            selectors.append(contentsOf: playablesSelectors)
        }
        if preferences.blockRecommendationsAndEndScreens {
            selectors.append(contentsOf: endScreenAndRecommendationSelectors)
        }
        if preferences.blockMembersOnlyAndPopups {
            selectors.append(contentsOf: membersAndPopupSelectors)
        }

        // Merge applicable parsed cosmetic selectors from Brave lists (excluding exceptions)
        let activeDomainRules = parsedCosmeticRules.filter { $0.applies(toHost: host) }
        let excludedSelectors = Set(activeDomainRules.filter { $0.isException }.map(\.selector))
        for rule in activeDomainRules where !rule.isException {
            guard !excludedSelectors.contains(rule.selector) else { continue }
            let lower = rule.selector.lowercased()
            // Never hide watch-page video title/metadata, comments, or suggested video panel boxes
            if lower.contains("ytm-slim-video-metadata") ||
                lower.contains("ytm-comments-entry-point") ||
                lower.contains("single-column-watch-next-modern-panels") {
                continue
            }
            // Keep Shorts rules gated by blockShorts, Playables by blockPlayables, etc.
            if !preferences.blockShorts && (lower.contains("shorts") || lower.contains("reel-shelf")) {
                continue
            }
            if !preferences.blockPlayables && lower.contains("playable") {
                continue
            }
            if !preferences.blockRecommendationsAndEndScreens && (lower.contains("endscreen") || lower.contains("ytp-ce-") || lower.contains("videowall")) {
                continue
            }
            if !preferences.blockMembersOnlyAndPopups && (lower.contains("members-only") || lower.contains("promo") || lower.contains("consent")) {
                continue
            }
            selectors.append(rule.selector)
        }

        // Deduplicate while preserving order
        var seen = Set<String>()
        let uniqueSelectors = selectors.filter { seen.insert($0).inserted }

        var cssChunks: [String] = []
        if !uniqueSelectors.isEmpty {
            // Chunk selectors into groups of 40 so a single bad selector never invalidates the whole rule
            for start in stride(from: 0, to: uniqueSelectors.count, by: 40) {
                let end = min(start + 40, uniqueSelectors.count)
                let joined = uniqueSelectors[start..<end].joined(separator: ",\n")
                cssChunks.append("""
                \(joined) {
                    display: none !important;
                    visibility: hidden !important;
                    height: 0 !important;
                    min-height: 0 !important;
                    margin: 0 !important;
                    padding: 0 !important;
                    pointer-events: none !important;
                }
                """)
            }
        }

        if preferences.hideThumbnails {
            cssChunks.append(focusModeThumbnailCSS)
        }

        return cssChunks.joined(separator: "\n\n")
    }

    /// Generates CSS that transforms YouTube into a clean, touch-friendly iPadOS multi-column grid with SF Pro typography.
    public static func buildIPadLayoutCSS(hideWebSidebarChrome: Bool = true) -> String {
        let chromeOverride = hideWebSidebarChrome ? """
        /* Collapse redundant YouTube web banners, web search, Open App prompts, and sidebars */
        ytd-mini-guide-renderer,
        tp-yt-app-drawer,
        #guide-button,
        #guide-spacer,
        ytd-app[mini-guide-visible] ytd-mini-guide-renderer,
        ytd-masthead#masthead,
        #masthead-container,
        ytm-mobile-topbar-renderer,
        ytm-mobile-topbar-renderer#header-bar,
        header.mobile-topbar-header,
        .mobile-topbar-header-background,
        .mobile-topbar-header-sign-in-button,
        button.topbar-button-search-button,
        ytm-app-banner-renderer,
        ytm-button-renderer:has(a[href^="vnd.youtube://"]),
        a[href^="vnd.youtube://"],
        a[aria-label="Open App"],
        ytm-pivot-bar-renderer,
        /* Hide horizontal topic/tag chips (All, Music, etc.) and Home top search/promo tiles */
        ytm-feed-filter-chip-bar-renderer,
        ytd-feed-filter-chip-bar-renderer,
        #chips-wrapper,
        yt-chip-cloud-renderer,
        iron-selector.chip-bar,
        .chip-bar-contents,
        ytm-search-bar-entry-point-view-model,
        ytm-rich-section-renderer:has(ytm-search-bar-entry-point-view-model),
        ytm-rich-item-renderer:has(ytm-search-bar-entry-point-view-model),
        ytm-brand-video-singleton-renderer,
        ytm-rich-section-renderer:has(ytm-brand-video-singleton-renderer),
        ytd-brand-video-singleton-renderer,
        ytd-rich-section-renderer:has(ytd-brand-video-singleton-renderer) {
            display: none !important;
            height: 0 !important;
            min-height: 0 !important;
        }
        ytd-page-manager#page-manager,
        ytm-app,
        .page-container,
        ytm-watch,
        ytm-browse,
        ytm-search {
            margin-left: 0 !important;
            margin-top: 0 !important;
            padding-top: 0 !important;
            --ytd-toolbar-offset: 0px !important;
            --ytm-header-height: 0px !important;
        }
        .player-container,
        .player-container.sticky-player,
        #player-container-id {
            top: 0px !important;
            margin-top: 0px !important;
        }
        ytm-watch.sticky-player .watch-below-the-player {
            margin-top: 0px !important;
        }
        ytd-app {
            --ytd-mini-guide-width: 0px !important;
        }
        """ : ""

        return """
        /* TubePad iPad-Style Adaptive Typography & Dark Gray Initial Backdrop */
        html, body, ytm-app, ytd-app, .page-container {
            background-color: #121214 !important;
            color-scheme: dark !important;
        }
        html, body, ytd-app, #content,
        h1, h2, h3, h4, span, a, yt-formatted-string {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "SF Pro Text", "Helvetica Neue", sans-serif !important;
            -webkit-font-smoothing: antialiased !important;
        }

        /* Responsive 3-to-4 column iPadOS video card grid */
        ytd-rich-grid-renderer {
            --ytd-rich-grid-items-per-row: 3 !important;
            --ytd-rich-grid-posts-per-row: 3 !important;
            --ytd-rich-grid-item-margin: 16px !important;
            --ytd-rich-grid-gutter-margin: 20px !important;
        }
        @media (min-width: 1320px) {
            ytd-rich-grid-renderer {
                --ytd-rich-grid-items-per-row: 4 !important;
                --ytd-rich-grid-posts-per-row: 4 !important;
            }
        }
        @media (max-width: 820px) {
            ytd-rich-grid-renderer {
                --ytd-rich-grid-items-per-row: 2 !important;
                --ytd-rich-grid-posts-per-row: 2 !important;
            }
        }

        /* Mobile / Tablet polymer grid: keep full-width sections spanning all columns and pack video cards cleanly */
        ytm-rich-grid-renderer .rich-grid-renderer-contents,
        .ytGridShelfViewModelGridShelfRow {
            display: grid !important;
            grid-template-columns: repeat(auto-fill, minmax(280px, 1fr)) !important;
            grid-auto-flow: dense !important;
            align-items: start !important;
            gap: 20px 16px !important;
            padding: 12px 20px !important;
        }
        ytm-rich-grid-renderer .rich-grid-renderer-contents > ytm-rich-section-renderer,
        ytm-rich-grid-renderer .rich-grid-renderer-contents > ytm-continuation-item-renderer,
        ytm-rich-grid-renderer .rich-grid-renderer-contents > ytm-feed-filter-chip-bar-renderer,
        ytm-rich-grid-renderer .rich-grid-renderer-contents > .rich-grid-section-header {
            grid-column: 1 / -1 !important;
            width: 100% !important;
        }
        ytm-rich-item-renderer,
        ytd-rich-item-renderer {
            width: 100% !important;
            margin: 0 !important;
        }
        ytm-rich-item-renderer:empty,
        ytd-rich-item-renderer:empty,
        ytm-rich-section-renderer:empty,
        [data-tubepad-empty="1"] {
            display: none !important;
        }

        /* Render Search Results as one continuous 3-4 column 16:9 grid matching Homepage */
        ytm-search,
        ytm-search ytm-section-list-renderer,
        ytd-search,
        ytd-search ytd-two-column-search-results-renderer,
        ytd-search #primary,
        ytd-search ytd-section-list-renderer {
            width: 100% !important;
            max-width: none !important;
            margin: 0 !important;
            padding: 0 !important;
            box-sizing: border-box !important;
        }
        /* Flatten section wrappers so search batches flow continuously without partial-row gaps */
        ytm-search ytm-item-section-renderer,
        ytm-search ytm-item-section-renderer > lazy-list,
        ytd-search ytd-item-section-renderer,
        ytd-search ytd-item-section-renderer > #contents {
            display: contents !important;
        }
        ytm-search ytm-section-list-renderer > lazy-list,
        ytd-search ytd-section-list-renderer > #contents {
            display: grid !important;
            grid-template-columns: repeat(auto-fill, minmax(280px, 1fr)) !important;
            grid-auto-flow: dense !important;
            align-items: start !important;
            gap: 20px 16px !important;
            padding: 12px 20px !important;
            width: 100% !important;
            box-sizing: border-box !important;
        }
        ytm-search ytm-continuation-item-renderer,
        ytm-search ytm-search-sub-menu-renderer,
        ytm-search ytm-shelf-renderer,
        ytm-search ytm-rich-section-renderer,
        ytd-search ytd-continuation-item-renderer,
        ytd-search ytd-shelf-renderer {
            grid-column: 1 / -1 !important;
            width: 100% !important;
        }
        /* Uniform tile dimensions for videos, playlists, mixes, albums, and channels in search */
        ytm-search ytm-video-with-context-renderer,
        ytm-search ytm-compact-playlist-renderer,
        ytm-search ytm-compact-radio-renderer,
        ytm-search ytm-compact-channel-renderer,
        ytm-search ytm-universal-watch-card-renderer,
        ytm-search yt-lockup-view-model {
            width: 100% !important;
            max-width: 100% !important;
            height: 325px !important;
            min-height: 325px !important;
            max-height: 325px !important;
            margin: 0 !important;
            padding: 0 !important;
            display: block !important;
            overflow: hidden !important;
            box-sizing: border-box !important;
        }
        ytm-search ytm-universal-watch-card-renderer {
            border-radius: 16px !important;
            border: 1px solid rgba(255, 255, 255, 0.12) !important;
            background: rgba(255, 255, 255, 0.04) !important;
            overflow-y: auto !important;
        }
        ytm-search ytm-compact-channel-renderer .YtmCompactMediaItemHost {
            display: flex !important;
            flex-direction: column !important;
            align-items: center !important;
            justify-content: center !important;
            text-align: center !important;
            height: 100% !important;
            padding: 16px !important;
            gap: 10px !important;
            border-radius: 16px !important;
            border: 1px solid rgba(255, 255, 255, 0.12) !important;
            background: rgba(255, 255, 255, 0.04) !important;
            box-sizing: border-box !important;
        }
        ytm-search ytm-compact-channel-renderer .YtmCompactMediaItemImage,
        ytm-search ytm-compact-channel-renderer ytm-compact-thumbnail {
            width: 96px !important;
            height: 96px !important;
            border-radius: 50% !important;
            overflow: hidden !important;
            margin: 0 auto !important;
        }
        ytm-search ytm-video-with-context-renderer ytm-media-item,
        ytm-search ytm-compact-playlist-renderer ytm-media-item,
        ytm-search ytm-compact-radio-renderer ytm-media-item,
        ytm-search ytm-compact-playlist-renderer .compact-media-item,
        ytm-search ytm-compact-radio-renderer .compact-media-item,
        ytm-search ytm-compact-radio-renderer .YtmCompactMediaItemHost {
            display: flex !important;
            flex-direction: column !important;
            width: 100% !important;
            height: 100% !important;
            margin: 0 !important;
            padding: 0 !important;
            gap: 8px !important;
            box-sizing: border-box !important;
        }
        ytm-search ytm-video-with-context-renderer a.media-item-thumbnail-container,
        ytm-search ytm-video-with-context-renderer ytm-thumbnail-cover,
        ytm-search ytm-video-with-context-renderer yt-thumbnail-view-model,
        ytm-search ytm-compact-playlist-renderer a.media-item-thumbnail-container,
        ytm-search ytm-compact-playlist-renderer .compact-media-item-image,
        ytm-search ytm-compact-playlist-renderer ytm-thumbnail-cover,
        ytm-search ytm-compact-playlist-renderer yt-thumbnail-view-model,
        ytm-search ytm-compact-radio-renderer a.media-item-thumbnail-container,
        ytm-search ytm-compact-radio-renderer .YtmCompactMediaItemImage,
        ytm-search ytm-compact-radio-renderer .compact-media-item-image,
        ytm-search ytm-compact-radio-renderer ytm-compact-thumbnail,
        ytm-search ytm-compact-radio-renderer ytm-thumbnail-cover,
        ytm-search ytm-compact-radio-renderer yt-thumbnail-view-model {
            width: 100% !important;
            min-width: 100% !important;
            max-width: 100% !important;
            aspect-ratio: 16 / 9 !important;
            height: auto !important;
            flex-shrink: 0 !important;
            border-radius: 16px !important;
            overflow: hidden !important;
            margin: 0 !important;
            padding: 0 !important;
            box-sizing: border-box !important;
        }
        ytm-search ytm-video-with-context-renderer .media-item-thumbnail-container img,
        ytm-search ytm-video-with-context-renderer ytm-thumbnail-cover img,
        ytm-search ytm-video-with-context-renderer yt-thumbnail-view-model img,
        ytm-search ytm-compact-playlist-renderer img,
        ytm-search ytm-compact-radio-renderer img {
            width: 100% !important;
            height: 100% !important;
            object-fit: cover !important;
        }
        ytm-search ytm-video-with-context-renderer .media-item-details,
        ytm-search ytm-video-with-context-renderer .media-item-info,
        ytm-search ytm-compact-playlist-renderer .media-item-details,
        ytm-search ytm-compact-playlist-renderer .compact-media-item-metadata,
        ytm-search ytm-compact-radio-renderer .media-item-details,
        ytm-search ytm-compact-radio-renderer .compact-media-item-metadata {
            width: 100% !important;
            min-width: 0 !important;
            height: auto !important;
            margin: 0 !important;
            padding: 2px 4px !important;
            box-sizing: border-box !important;
        }
        /* Hide empty/collapsed search tiles */
        ytm-search ytm-video-with-context-renderer:empty,
        ytm-search ytm-compact-playlist-renderer:empty,
        ytm-search ytm-compact-radio-renderer:empty,
        ytm-search ytm-shelf-renderer:empty {
            display: none !important;
        }

        /* Large 16pt rounded thumbnails & touch-friendly spacing */
        ytd-thumbnail,
        ytd-thumbnail #thumbnail,
        ytd-thumbnail img,
        yt-thumbnail-view-model,
        .yt-thumbnail-view-model,
        .ytp-videowall-still-image,
        ytd-playlist-thumbnail,
        ytm-media-item .media-item-thumbnail-container {
            border-radius: 16px !important;
            overflow: hidden !important;
        }

        ytd-rich-item-renderer {
            transition: transform 0.18s ease !important;
        }
        ytd-rich-item-renderer:hover {
            transform: translateY(-2px) !important;
        }

        /* Never show dormant player/cinematics black bar on browse/home pages */
        html.tubepad-browse-mode #player-container-id,
        html.tubepad-browse-mode .player-container,
        html.tubepad-browse-mode #player-cinematics-container,
        body:not(:has(ytm-watch)) #player-container-id,
        body:not(:has(ytm-watch)) .player-container,
        body:not(:has(ytm-watch)) #player-cinematics-container {
            display: none !important;
            padding: 0 !important;
            margin: 0 !important;
            height: 0 !important;
        }

        /* Rounded bordered blocks for video, video name/metadata, comments, and suggested videos */
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-watch .player-container,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-watch #player-container-id {
            padding: 10px 14px 10px 14px !important;
            box-sizing: border-box !important;
            background: #121214 !important;
        }
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) #movie_player,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .html5-video-player {
            border-radius: 16px !important;
            border: 1px solid rgba(255, 255, 255, 0.12) !important;
            box-shadow: 0 8px 28px rgba(0, 0, 0, 0.28) !important;
            overflow: hidden !important;
        }
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-slim-video-metadata-section-renderer,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytd-watch-metadata {
            display: block !important;
            border-radius: 16px !important;
            border: 1px solid rgba(255, 255, 255, 0.12) !important;
            background: rgba(255, 255, 255, 0.04) !important;
            padding: 14px 16px !important;
            margin: 12px 14px !important;
            box-sizing: border-box !important;
        }
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-single-column-watch-next-results-renderer > ytm-item-section-renderer,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-comment-section-renderer,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytd-comments#comments {
            display: block !important;
            border-radius: 16px !important;
            border: 1px solid rgba(255, 255, 255, 0.12) !important;
            background: rgba(255, 255, 255, 0.04) !important;
            padding: 12px 16px !important;
            margin: 12px 14px !important;
            box-sizing: border-box !important;
        }
        @media (min-width: 900px) {
            html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-watch,
            html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .player-container,
            html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .player-container.sticky-player,
            html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) #player-container-id {
                width: calc(100vw - 348px) !important;
                max-width: calc(100vw - 348px) !important;
                left: 0 !important;
                right: auto !important;
            }
            html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .player-container #player,
            html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .player-container .player-api,
            html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .player-container #movie_player {
                width: 100% !important;
                max-width: 100% !important;
            }
            html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container {
                position: fixed !important;
                top: 10px !important;
                right: 14px !important;
                bottom: 12px !important;
                left: auto !important;
                width: 320px !important;
                margin: 0 !important;
                overflow-y: auto !important;
                z-index: 20 !important;
            }
        }
        @media (max-width: 899px) {
            html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container {
                position: static !important;
                width: auto !important;
                margin: 12px 14px !important;
            }
        }
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) #related,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytd-watch-next-secondary-results-renderer {
            display: block !important;
            border-radius: 16px !important;
            border: 1px solid rgba(255, 255, 255, 0.12) !important;
            background: rgba(255, 255, 255, 0.04) !important;
            padding: 12px !important;
            box-sizing: border-box !important;
        }
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container > ytm-item-section-renderer,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container ytm-video-with-context-renderer,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container ytm-compact-video-renderer,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container ytm-media-item {
            width: 100% !important;
            max-width: 100% !important;
            box-sizing: border-box !important;
        }
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container ytm-media-item .media-item-thumbnail-container,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container yt-thumbnail-view-model,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container ytm-thumbnail-cover,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container a.media-item-thumbnail-container {
            width: 100% !important;
            aspect-ratio: 16 / 9 !important;
            height: auto !important;
            border-radius: 12px !important;
            overflow: hidden !important;
        }
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container yt-thumbnail-view-model img,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container ytm-thumbnail-cover img,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container .yt-core-image {
            width: 100% !important;
            height: 100% !important;
            object-fit: cover !important;
        }
        /* Combine Mix/Playlist panel inside .related-items-container as one unified panel */
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-engagement-panel[data-tubepad-docked-wrap="1"],
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .playlist-entrypoint-background-protection,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) ytm-playlist-panel-entry-point,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container .engagement-panel-playlist [aria-label="Close"] {
            display: none !important;
        }
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container ytm-engagement-panel-section-list-renderer.engagement-panel-playlist {
            display: block !important;
            position: static !important;
            width: 100% !important;
            height: auto !important;
            max-height: none !important;
            overflow: visible !important;
            background: transparent !important;
            margin: 0 0 14px 0 !important;
            padding: 0 0 12px 0 !important;
            border-bottom: 1px solid rgba(255, 255, 255, 0.12) !important;
        }
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container .engagement-panel-playlist .engagement-panel-content,
        html:not(.tubepad-pip-mode):not(.tubepad-miniplayer-mode) .related-items-container .engagement-panel-playlist ytm-playlist-panel-renderer {
            height: auto !important;
            max-height: none !important;
            overflow: visible !important;
            background: transparent !important;
        }

        /* Never show mobile "Tap to unmute" overlay on macOS */
        button.ytp-unmute,
        .ytp-unmute,
        .ytp-unmute-inner,
        .ytp-unmute-text,
        .ytp-unmute-box {
            display: none !important;
            opacity: 0 !important;
            pointer-events: none !important;
        }

        /* Docked in-app Mini-Player: aligned video keeping ONLY YouTube's native player controls */
        html.tubepad-miniplayer-mode,
        html.tubepad-miniplayer-mode body {
            margin: 0 !important;
            padding: 0 !important;
            overflow: hidden !important;
            background: #121214 !important;
            width: 100vw !important;
            height: 100vh !important;
        }
        html.tubepad-miniplayer-mode ytm-mobile-topbar-renderer,
        html.tubepad-miniplayer-mode ytd-masthead,
        html.tubepad-miniplayer-mode #below,
        html.tubepad-miniplayer-mode #secondary,
        html.tubepad-miniplayer-mode .watch-below-the-player,
        html.tubepad-miniplayer-mode ytm-watch-metadata,
        html.tubepad-miniplayer-mode ytm-single-column-watch-next-results-renderer,
        html.tubepad-miniplayer-mode ytm-cinematic-container-renderer {
            display: none !important;
        }
        html.tubepad-miniplayer-mode #player-container-id,
        html.tubepad-miniplayer-mode #player,
        html.tubepad-miniplayer-mode #movie_player,
        html.tubepad-miniplayer-mode .html5-video-player,
        html.tubepad-miniplayer-mode .html5-video-container {
            position: fixed !important;
            inset: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            max-width: none !important;
            max-height: none !important;
            margin: 0 !important;
            padding: 0 !important;
            border-radius: 0 !important;
            z-index: 2147483645 !important;
        }
        html.tubepad-miniplayer-mode video.html5-main-video {
            position: fixed !important;
            inset: 0 !important;
            left: 0 !important;
            top: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            transform: none !important;
            object-fit: contain !important;
        }

        /* Clean edge-to-edge PiP mode with zero black bars or player chrome */
        html.tubepad-pip-mode,
        html.tubepad-pip-mode body {
            margin: 0 !important;
            padding: 0 !important;
            overflow: hidden !important;
            background: transparent !important;
            width: 100vw !important;
            height: 100vh !important;
        }
        html.tubepad-pip-mode ytm-mobile-topbar-renderer,
        html.tubepad-pip-mode ytd-masthead,
        html.tubepad-pip-mode #below,
        html.tubepad-pip-mode #secondary,
        html.tubepad-pip-mode .watch-below-the-player,
        html.tubepad-pip-mode ytm-watch-metadata,
        html.tubepad-pip-mode ytm-single-column-watch-next-results-renderer,
        html.tubepad-pip-mode .ytp-chrome-top,
        html.tubepad-pip-mode .ytp-chrome-bottom,
        html.tubepad-pip-mode .ytp-gradient-top,
        html.tubepad-pip-mode .ytp-gradient-bottom,
        html.tubepad-pip-mode .ytp-pause-overlay,
        html.tubepad-pip-mode .player-controls-content,
        html.tubepad-pip-mode ytm-custom-control,
        html.tubepad-pip-mode .ytp-watermark,
        html.tubepad-pip-mode .ytp-ce-element,
        html.tubepad-pip-mode .ytp-cards-teaser {
            display: none !important;
            opacity: 0 !important;
            pointer-events: none !important;
        }
        html.tubepad-pip-mode #player-container-id,
        html.tubepad-pip-mode #player,
        html.tubepad-pip-mode #movie_player,
        html.tubepad-pip-mode .html5-video-player,
        html.tubepad-pip-mode .html5-video-container {
            position: fixed !important;
            inset: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            max-width: none !important;
            max-height: none !important;
            margin: 0 !important;
            padding: 0 !important;
            border-radius: 0 !important;
            background: transparent !important;
            z-index: 2147483646 !important;
        }
        html.tubepad-pip-mode video.html5-main-video {
            position: fixed !important;
            inset: 0 !important;
            left: 0 !important;
            top: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            transform: none !important;
            object-fit: cover !important;
            background: transparent !important;
            z-index: 2147483647 !important;
        }

        \(chromeOverride)
        """
    }

    // MARK: - Selector Catalogs

    private static let coreAdSelectors: [String] = [
        "#masthead-ad",
        "#player-ads",
        "#offer-module",
        "ytd-ad-slot-renderer",
        "ytd-in-feed-ad-layout-renderer",
        "ytd-banner-promo-renderer",
        "ytd-promoted-sparkles-web-renderer",
        "ytd-promoted-sparkles-text-search-renderer",
        "ytd-display-ad-renderer",
        "ytd-companion-slot-renderer",
        "ytd-action-companion-ad-renderer",
        "ytd-merch-shelf-renderer",
        "ytd-rich-item-renderer:has(> #content > ytd-ad-slot-renderer)",
        "ytm-rich-item-renderer:has(ytm-promoted-sparkles-web-renderer)",
        "ytm-rich-item-renderer:has(ad-slot-renderer)",
        "ytm-rich-item-renderer:has(ytm-ad-slot-renderer)",
        "ytm-video-with-context-renderer:has(ytm-promoted-sparkles-web-renderer)",
        "ytm-video-with-context-renderer:has(ad-slot-renderer)",
        "ytm-video-with-context-renderer:has(ytm-ad-slot-renderer)",
        "ytm-search-pyv-renderer",
        "ytm-rich-section-renderer:has(ytm-promoted-sparkles-web-renderer)",
        "ytm-rich-section-renderer:has(ad-slot-renderer)",
        "ytm-rich-section-renderer:has(ytm-ad-slot-renderer)",
        "ad-slot-renderer",
        "ytm-ad-slot-renderer",
        "ytm-promoted-sparkles-web-renderer",
        "ytm-companion-ad-renderer",
        ".video-ads",
        ".ytp-ad-module",
        ".ytp-ad-overlay-container",
        ".ytp-ad-player-overlay",
        ".ytp-ad-progress-list",
        ".ytp-ad-text"
    ]

    private static let shortsSelectors: [String] = [
        "ytd-rich-shelf-renderer[is-shorts]",
        "ytd-reel-shelf-renderer",
        "ytm-reel-shelf-renderer",
        "ytd-rich-section-renderer:has(ytd-rich-shelf-renderer[is-shorts])",
        "ytm-rich-section-renderer:has(ytm-reel-shelf-renderer)",
        "ytm-rich-section-renderer:has(ytm-shorts-lockup-view-model)",
        "ytm-rich-section-renderer:has(a[href*=\"/shorts/\"])",
        "grid-shelf-view-model:has(a[href*=\"/shorts/\"])",
        "ytd-video-renderer:has(a[href^=\"/shorts/\"])",
        "ytd-grid-video-renderer:has(a[href^=\"/shorts/\"])",
        "ytd-rich-item-renderer:has(a[href^=\"/shorts/\"])",
        "ytm-rich-item-renderer:has(a[href*=\"/shorts/\"])",
        "ytm-rich-item-renderer:has(ytm-shorts-lockup-view-model)",
        "ytm-video-with-context-renderer:has(a[href*=\"/shorts/\"])",
        "ytm-video-with-context-renderer:has(ytm-shorts-lockup-view-model)",
        "ytm-compact-video-renderer:has(a[href*=\"/shorts/\"])",
        "ytm-shelf-renderer:has(ytm-reel-shelf-renderer)",
        "ytm-shelf-renderer:has(ytm-shorts-lockup-view-model)",
        "ytd-guide-entry-renderer:has(a[title=\"Shorts\"])",
        "ytd-mini-guide-entry-renderer[aria-label=\"Shorts\"]",
        "ytm-pivot-bar-item-renderer:has(.pivot-shorts)",
        "ytm-shorts-lockup-view-model",
        "yt-chip-cloud-chip-renderer:has([title=\"Shorts\"])",
        "yt-tab-shape[tab-title=\"Shorts\"]"
    ]

    private static let playablesSelectors: [String] = [
        "ytd-rich-section-renderer:has(a[href*=\"/playables\"])",
        "ytm-rich-section-renderer:has(a[href*=\"/playables\"])",
        "ytd-rich-shelf-renderer:has(a[href*=\"/playables\"])",
        "ytd-mini-game-card-view-model",
        "ytd-rich-item-renderer:has(a[href*=\"/playables\"])",
        "ytm-rich-item-renderer:has(a[href*=\"/playables\"])",
        "a[href^=\"/playables\"]"
    ]

    private static let endScreenAndRecommendationSelectors: [String] = [
        ".ytp-ce-element",
        ".ytp-ce-covering-overlay",
        ".ytp-ce-element-shadow",
        ".ytp-endscreen-content",
        ".html5-endscreen",
        ".ytp-videowall-still",
        ".ytp-autonav-endscreen-upnext-container",
        ".ytp-cards-teaser",
        ".ytp-cards-button"
    ]

    private static let membersAndPopupSelectors: [String] = [
        "ytd-rich-item-renderer:has(.badge-style-type-members-only)",
        "ytm-rich-item-renderer:has(.badge-style-type-members-only)",
        "ytd-grid-video-renderer:has(.badge-style-type-members-only)",
        "ytd-video-renderer:has(.badge-style-type-members-only)",
        "ytd-compact-video-renderer:has(.badge-style-type-members-only)",
        "ytd-rich-item-renderer:has([aria-label*=\"Members only\"])",
        "ytm-rich-item-renderer:has([aria-label*=\"Members only\"])",
        "ytd-mealbar-promo-renderer",
        "yt-mealbar-promo-renderer",
        "ytd-statement-banner-renderer",
        "ytd-consent-bump-v2-lightbox",
        "tp-yt-iron-overlay-backdrop.opened",
        "ytm-app-banner-renderer",
        "ytd-popup-container tp-yt-paper-dialog:has(a[href*=\"/premium\"])"
    ]

    private static let focusModeThumbnailCSS: String = """
    ytd-thumbnail img,
    yt-thumbnail-view-model img,
    .yt-thumbnail-view-model img,
    .ytp-videowall-still-image,
    ytd-playlist-thumbnail img,
    img.yt-core-image[src*="ytimg.com"] {
        opacity: 0 !important;
        visibility: hidden !important;
    }
    ytd-thumbnail,
    yt-thumbnail-view-model {
        background: rgba(128, 128, 140, 0.14) !important;
        border: 1px solid rgba(128, 128, 140, 0.18) !important;
    }
    """
}
