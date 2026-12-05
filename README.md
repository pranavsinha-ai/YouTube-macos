# TubePad — Native macOS iPad-Style YouTube Client + Brave Filter Engine

**TubePad** is a native macOS 14.0+ (Sonoma / Sequoia) desktop YouTube application built with **Swift 5.10**, **SwiftUI**, **AppKit**, and **WebKit (`WKWebView`)**. It pairs the clean, adaptive multi-column iPadOS YouTube layout with an integrated ad, tracker, and distraction-blocking engine powered by **Brave's open-source `adblock-lists` and `adblock-resources`**.

---

## Key Features

### 1. Authentic iPad-Style macOS UI
- **Collapsible Translucent Sidebar (`NavigationSplitView`):** Native macOS `.sidebar` / `.ultraThinMaterial` backing with top-level **Home**, **Shorts** (auto-hidden when Shorts blocking is active), **Subscriptions**, **You (Library)**, and **Filter Settings** tabs.
- **Expandable Subscriptions & Playlists:** Dynamically syncs subscribed channels and playlists from your signed-in YouTube session, plus quick access to Watch Later, Liked Videos, and History.
- **Adaptive 3-to-4 Column Video Grid:** Uses an iPadOS 17.5 Safari User-Agent (`Mozilla/5.0 (iPad; CPU OS 17_5 like Mac OS X) ...`) paired with injected responsive CSS (`16pt` rounded thumbnails, SF Pro typography, and 3–4 column grid density).
- **Docking Bottom-Right Mini-Player & Native PiP:** Navigating to Home, Subscriptions, Library, or Filter Settings while watching docks playback into an uninterrupted bottom-right floating Mini-Player (`360×202` 16:9) with Play/Pause, PiP, Expand, and Close controls.
- **Background Audio Playback:** Maintains `ProcessInfo` media activity assertions and overrides Page Visibility so audio keeps playing when the window is minimized.

### 2. Brave YouTube Blocklist & Scriptlet Engine (`TubePadCore`)
- **WebKit Content Blocking (`WKContentRuleListStore`):** Parses AdBlock Plus / Brave rules (`||domain^`, `$xmlhttprequest`, `$third-party`, `@@` exceptions, `$domain=`) into chunked WebKit JSON rule lists blocking `doubleclick.net`, `googlesyndication.com`, `/api/stats/ads`, `/pagead/`, `/ptracking`, `/get_midroll_info`, and `/youtubei/v1/player/ad_break`.
- **`.atDocumentStart` Scriptlets:** Injects `json-prune`, `set-constant`, `abort-on-property-read`, `abort-on-property-write`, and `brave-yt-sabr-fix` into `WKContentWorld.page` to strip `adPlacements`, `playerAds`, `adSlots`, and `adBreakHeartbeatParams` from `ytInitialPlayerResponse`, `JSON.parse`, and `Response.prototype.json` before the player boots.
- **Individual Filter Settings Toggles (Live DOM Updates Without Reload):**
  - **Brave Default Adblock & Privacy Filters**
  - **Block YouTube Shorts** (hides Shorts shelves, removes sidebar tab, and redirects `/shorts/<id>` -> `/watch?v=<id>`)
  - **Block YouTube Playables**
  - **Block Recommended Content & End-Screen Cards**
  - **Block Auto-Dubbed Audio Tracks** (forces original creator audio track)
  - **Block Members-Only Videos & Promotional Popups / Cookie Banners**
  - **Hide Video Thumbnails (Focus Mode)**
- **7-Day Auto-Updater:** Fetches updated filter lists from `brave/adblock-lists` and `brave/adblock-resources` on launch (if stale) and every 7 days in the background, caching locally under `~/Library/Application Support/TubePad/Filters/` with bundled fallback snapshots.

---

## Keyboard Shortcuts & Trackpad Gestures

| Shortcut / Gesture | Action |
|---|---|
| `Space` | Play / Pause active video |
| `F` | Toggle player fullscreen |
| `P` | Toggle native macOS Picture-in-Picture (floats across Spaces) |
| `⌘F` | Focus YouTube search bar |
| Trackpad Pinch | Smooth zoom (`WKWebView.allowsMagnification`) |
| Trackpad Two-Finger Swipe | Back / Forward history navigation |

---

## Building & Running

### Requirements
- macOS 14.0+ (Sonoma or Sequoia) / iPadOS 17.0+
- Xcode 15.4+ / Swift 5.10+

### Run Unit & Scriptlet Tests
```bash
swift test
```

### Build Native macOS `YouTube.app` Bundle
```bash
./scripts/build-app.sh release
open build/YouTube.app
```

### Build Native iPadOS App (`YouTube iPadOS`)
Open `YouTube.xcodeproj` in Xcode and select the **`YouTube iPadOS`** scheme to run on an iPad or iPadOS Simulator, or build from the terminal:
```bash
./scripts/build-ipados.sh simulator Release   # outputs build/iPadOS/YouTube-iPadOS-simulator.app
./scripts/build-ipados.sh device Release      # outputs build/iPadOS/YouTube-iPadOS-device.app
```

---

## Signing In with Google (Manual Step for Subscriptions Sync)

TubePad shares session cookies across its Browse and Player WebViews via `WKWebsiteDataStore.default()`, keeping your login entirely local on your Mac:

1. Launch **TubePad**.
2. In the left sidebar under **Library → Subscriptions**, click **Sign In to YouTube** (or click the **Sign in** button inside YouTube's top bar).
3. Complete Google OAuth sign-in (including any 2FA / Passkey prompt).
4. Once signed in, reload or navigate to **Home** / **Subscriptions** — TubePad will automatically populate your **Subscribed Channels** and **Playlists** in the collapsible left sidebar.

---

## Architecture Overview

```text
Sources/
├── TubePadCore/                  # Testable adblock & routing engine
│   ├── AdblockRuleParser.swift   # ABP / EasyList / Brave rule + ##+js() parser
│   ├── ContentRuleListCompiler.swift # Compiles network rules -> WKContentRuleList JSON
│   ├── CosmeticCSSBuilder.swift  # Dynamic cosmetic CSS + iPad 3-4 col grid CSS
│   ├── ScriptletBuilder.swift    # .atDocumentStart scriptlets + live DOM updater
│   ├── FilterListManager.swift   # Caching, 7-day Brave updater, live WebView sync
│   ├── YouTubeURLRouter.swift    # /shorts/ -> /watch?v= rewriter & tracking cleaner
│   └── Resources/Filters/        # Bundled Brave fallback lists
├── TubePad/                      # SwiftUI + AppKit + WebKit macOS app
│   ├── TubePadApp.swift
│   ├── State/AppState.swift
│   ├── WebKit/{WebSessionManager,WebViewContainer,KeyboardMonitor}.swift
│   └── UI/{MainSplitView,SidebarView,MiniPlayerOverlay,FilterSettingsView}.swift
└── Tests/TubePadTests/
    └── AdblockEngineTests.swift
```
