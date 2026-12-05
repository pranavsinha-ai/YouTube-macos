#if os(iOS)
import AVFoundation
import AVKit
import Speech
import SwiftUI
import TubePadCore
import UIKit

/// Native iOS/iPadOS AirPlay 2 route picker button.
struct AirPlayPickerButton: UIViewRepresentable {
    var tintColor: UIColor = .white

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: .zero)
        picker.tintColor = tintColor
        picker.activeTintColor = UIColor.systemRed
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
    }
}

/// On-device Speech Recognition controller for YouTube voice search on iPhone & iPad.
@MainActor
final class VoiceSearchController: ObservableObject {
    @Published var isListening: Bool = false
    @Published var transcript: String = ""
    @Published var errorMessage: String?

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale.current)

    func startListening(onFinalResult: @escaping (String) -> Void) {
        stopListening()
        errorMessage = nil
        transcript = ""

        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            Task { @MainActor in
                guard let self else { return }
                guard authStatus == .authorized else {
                    self.errorMessage = "Enable Speech Recognition in Settings to use Voice Search."
                    return
                }
                AVAudioApplication.requestRecordPermission { [weak self] granted in
                    Task { @MainActor in
                        guard let self else { return }
                        guard granted else {
                            self.errorMessage = "Enable Microphone access in Settings to use Voice Search."
                            return
                        }
                        self.beginAudioCapture(onFinalResult: onFinalResult)
                    }
                }
            }
        }
    }

    private func beginAudioCapture(onFinalResult: @escaping (String) -> Void) {
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "Speech recognition is currently unavailable."
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            self.recognitionRequest = request

            let inputNode = audioEngine.inputNode
            let recordingFormat = inputNode.outputFormat(forBus: 0)
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak request] buffer, _ in
                request?.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()
            isListening = true

            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                        if result.isFinal {
                            let finalText = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                            self.stopListening()
                            if !finalText.isEmpty {
                                onFinalResult(finalText)
                            }
                        }
                    } else if let error {
                        self.errorMessage = error.localizedDescription
                        self.stopListening()
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
            stopListening()
        }
    }

    func stopListening() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
        WebSessionManager.configureAudioSession()
    }
}

/// Horizontal category filter chips on Home (matching official iOS/iPadOS YouTube chip strip).
struct IOSCategoryChipBar: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager

    private let builtInChips: [TopicTagItem] = [
        TopicTagItem(title: "All", systemImage: "sparkles"),
        TopicTagItem(title: "Gaming", systemImage: "gamecontroller.fill"),
        TopicTagItem(title: "Music", systemImage: "music.note"),
        TopicTagItem(title: "Live", systemImage: "dot.radiowaves.left.and.right"),
        TopicTagItem(title: "Podcasts", systemImage: "mic.fill"),
        TopicTagItem(title: "Recently uploaded", systemImage: "clock.badge.checkmark", fallbackURL: YouTubeURLRouter.searchURL(for: "recently uploaded")),
        TopicTagItem(title: "Watched", systemImage: "checkmark.circle", fallbackURL: URL(string: "https://www.youtube.com/feed/history"))
    ]

    private var mergedTags: [TopicTagItem] {
        var combined = builtInChips
        var seen = Set(builtInChips.map { $0.title.lowercased() })
        for tag in appState.topicTags {
            let lower = tag.title.lowercased()
            if !seen.contains(lower) {
                seen.insert(lower)
                combined.append(tag)
            }
        }
        return combined
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    appState.triggerHaptic(.light)
                    appState.isExploreSheetPresented = true
                } label: {
                    Image(systemName: "safari")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 40, height: 32)
                        .background(Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                ForEach(mergedTags) { tag in
                    let isSelected = appState.activeExploreDestination == nil &&
                        appState.selectedTopicTag.caseInsensitiveCompare(tag.title) == .orderedSame
                    Button {
                        appState.triggerHaptic(.light)
                        appState.activeExploreDestination = nil
                        appState.selectTopicTag(tag, webSession: webSession)
                    } label: {
                        Text(tag.title)
                            .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? Color.white : Color.white.opacity(0.13))
                            )
                            .foregroundStyle(isSelected ? Color.black : Color.white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .background(appState.themePreference.canvasColor)
    }
}

/// Interactive Brave Shields control center tailored for iOS & iPadOS.
struct BraveShieldSheetView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager
    @ObservedObject var filterManager: FilterListManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: filterManager.preferences.coreAdsEnabled ? "shield.checkered" : "shield.slash.fill")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(filterManager.preferences.coreAdsEnabled ? .orange : .secondary)
                            .frame(width: 52, height: 52)
                            .background((filterManager.preferences.coreAdsEnabled ? Color.orange : Color.gray).opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(filterManager.preferences.coreAdsEnabled ? "Brave Shields are UP" : "Brave Shields are DOWN")
                                .font(.headline)
                            Text("YouTube Ads, Trackers & Annoyance Blocking")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $filterManager.preferences.coreAdsEnabled)
                            .labelsHidden()
                            .tint(.orange)
                    }
                    .padding(.vertical, 4)

                    HStack {
                        shieldMetric(label: "Network Rules", value: filterManager.stats.networkRuleCount)
                        Spacer()
                        shieldMetric(label: "Cosmetic", value: filterManager.stats.cosmeticSelectorCount)
                        Spacer()
                        shieldMetric(label: "Scriptlets", value: filterManager.stats.scriptletCount)
                        Spacer()
                        shieldMetric(label: "Shards", value: filterManager.stats.compiledShardCount)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("youtube.com Protection")
                }

                Section("Brave YouTube Filters (Live Apply)") {
                    Toggle("Block YouTube Shorts", isOn: $filterManager.preferences.blockShorts)
                    Toggle("Block Playables Games", isOn: $filterManager.preferences.blockPlayables)
                    Toggle("Block Recommendations & End Screens", isOn: $filterManager.preferences.blockRecommendationsAndEndScreens)
                    Toggle("Force Original Audio (No Auto-Dub)", isOn: $filterManager.preferences.blockAutoDubbedAudio)
                    Toggle("Block Members-Only & Promo Popups", isOn: $filterManager.preferences.blockMembersOnlyAndPopups)
                    Toggle("Focus Mode (Hide Thumbnails)", isOn: $filterManager.preferences.hideThumbnails)
                }

                Section("Privacy & Playback") {
                    Toggle("Incognito Mode (Pause Local History)", isOn: Binding(
                        get: { appState.isIncognito },
                        set: { webSession.toggleIncognito($0) }
                    ))
                    Toggle("Restricted Mode", isOn: Binding(
                        get: { appState.restrictedModeEnabled },
                        set: { webSession.toggleRestrictedMode($0) }
                    ))
                    Picker("Appearance Theme", selection: $appState.themePreference) {
                        ForEach(AppState.IOSThemePreference.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    Picker("Double-Tap Seek Interval", selection: $appState.doubleTapSeekSeconds) {
                        ForEach([5.0, 10.0, 15.0, 30.0, 60.0], id: \.self) { sec in
                            Text("\(Int(sec))s").tag(sec)
                        }
                    }
                }

                Section("Filter Lists") {
                    Button {
                        Task { await filterManager.checkForUpdates(force: true) }
                    } label: {
                        HStack {
                            Label(filterManager.isUpdating ? "Updating Brave Lists..." : "Update Brave Filter Lists Now", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if filterManager.isUpdating {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(filterManager.isUpdating)

                    if let error = filterManager.stats.lastError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("Brave Shields")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(appState.themePreference.preferredColorScheme)
    }

    private func shieldMetric(label: String, value: Int) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.headline.monospacedDigit())
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

/// Full-featured predictive YouTube Search overlay with Voice Search, History & Search Filters.
struct IOSSearchSheetView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager
    @StateObject private var voiceController = VoiceSearchController()
    @Environment(\.dismiss) private var dismiss
    @FocusState private var fieldFocused: Bool
    @State private var showFilters: Bool = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Search Bar + Voice Mic + Filter Toggle
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search YouTube", text: $appState.searchQuery)
                            .submitLabel(.search)
                            .autocorrectionDisabled(true)
                            .textInputAutocapitalization(.never)
                            .focused($fieldFocused)
                            .onSubmit {
                                appState.confirmSearch(webSession: webSession)
                                dismiss()
                            }

                        if !appState.searchQuery.isEmpty {
                            Button {
                                appState.searchQuery = ""
                                appState.dismissSuggestions()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        if voiceController.isListening {
                            voiceController.stopListening()
                        } else {
                            voiceController.startListening { spoken in
                                appState.searchQuery = spoken
                                appState.submitSearch(webSession: webSession)
                                dismiss()
                            }
                        }
                    } label: {
                        Image(systemName: voiceController.isListening ? "mic.fill" : "mic")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(voiceController.isListening ? .red : .white)
                            .frame(width: 38, height: 38)
                            .background(.white.opacity(0.1), in: Circle())
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showFilters.toggle()
                        }
                    } label: {
                        Image(systemName: appState.searchFilters.isDefault ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(appState.searchFilters.isDefault ? .white : .orange)
                            .frame(width: 38, height: 38)
                            .background(.white.opacity(0.1), in: Circle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if voiceController.isListening {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(.red)
                        Text(voiceController.transcript.isEmpty ? "Listening for search query..." : voiceController.transcript)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Stop") { voiceController.stopListening() }
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                } else if let voiceErr = voiceController.errorMessage {
                    Text(voiceErr)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }

                if showFilters {
                    searchFiltersBar
                }

                Divider()

                List {
                    if !appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if !appState.searchSuggestions.isEmpty {
                            Section("Suggestions") {
                                ForEach(appState.searchSuggestions, id: \.self) { suggestion in
                                    Button {
                                        appState.selectSuggestion(suggestion, webSession: webSession)
                                        dismiss()
                                    } label: {
                                        Label(suggestion, systemImage: "magnifyingglass")
                                            .foregroundStyle(.primary)
                                    }
                                }
                            }
                        } else {
                            Button {
                                appState.confirmSearch(webSession: webSession)
                                dismiss()
                            } label: {
                                Label("Search \"\(appState.searchQuery)\"", systemImage: "magnifyingglass")
                            }
                        }
                    } else if appState.isIncognito {
                        Section {
                            Label("Incognito Mode is active — recent searches are paused.", systemImage: "eyeglasses")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else if !appState.recentSearches.isEmpty {
                        Section {
                            ForEach(appState.recentSearches, id: \.self) { item in
                                HStack {
                                    Button {
                                        appState.searchQuery = item
                                        appState.submitSearch(webSession: webSession)
                                        dismiss()
                                    } label: {
                                        Label(item, systemImage: "clock.arrow.circlepath")
                                            .foregroundStyle(.primary)
                                    }
                                    Spacer()
                                    Button {
                                        appState.removeRecentSearch(item)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        } header: {
                            HStack {
                                Text("Recent Searches")
                                Spacer()
                                Button("Clear") {
                                    appState.clearRecentSearches()
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
            .background(appState.themePreference.canvasColor)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        voiceController.stopListening()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Search") {
                        appState.confirmSearch(webSession: webSession)
                        dismiss()
                    }
                    .disabled(appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    fieldFocused = true
                }
            }
            .onDisappear {
                voiceController.stopListening()
            }
        }
        .preferredColorScheme(appState.themePreference.preferredColorScheme)
    }

    private var searchFiltersBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(YouTubeSearchFilterOptions.UploadDate.allCases) { opt in
                        Button {
                            appState.searchFilters.uploadDate = opt
                        } label: {
                            if appState.searchFilters.uploadDate == opt {
                                Label(opt.rawValue, systemImage: "checkmark")
                            } else {
                                Text(opt.rawValue)
                            }
                        }
                    }
                } label: {
                    filterChip(title: appState.searchFilters.uploadDate == .any ? "Upload date" : appState.searchFilters.uploadDate.rawValue, active: appState.searchFilters.uploadDate != .any)
                }

                Menu {
                    ForEach(YouTubeSearchFilterOptions.ResultType.allCases) { opt in
                        Button {
                            appState.searchFilters.resultType = opt
                        } label: {
                            if appState.searchFilters.resultType == opt {
                                Label(opt.rawValue, systemImage: "checkmark")
                            } else {
                                Text(opt.rawValue)
                            }
                        }
                    }
                } label: {
                    filterChip(title: appState.searchFilters.resultType == .all ? "Type" : appState.searchFilters.resultType.rawValue, active: appState.searchFilters.resultType != .all)
                }

                Menu {
                    ForEach(YouTubeSearchFilterOptions.Duration.allCases) { opt in
                        Button {
                            appState.searchFilters.duration = opt
                        } label: {
                            if appState.searchFilters.duration == opt {
                                Label(opt.rawValue, systemImage: "checkmark")
                            } else {
                                Text(opt.rawValue)
                            }
                        }
                    }
                } label: {
                    filterChip(title: appState.searchFilters.duration == .any ? "Duration" : appState.searchFilters.duration.rawValue, active: appState.searchFilters.duration != .any)
                }

                Button { appState.searchFilters.is4K.toggle() } label: { filterChip(title: "4K", active: appState.searchFilters.is4K) }
                Button { appState.searchFilters.isHD.toggle() } label: { filterChip(title: "HD", active: appState.searchFilters.isHD) }
                Button { appState.searchFilters.subtitlesCC.toggle() } label: { filterChip(title: "Subtitles/CC", active: appState.searchFilters.subtitlesCC) }
                Button { appState.searchFilters.isLive.toggle() } label: { filterChip(title: "Live", active: appState.searchFilters.isLive) }
                Button { appState.searchFilters.isHDR.toggle() } label: { filterChip(title: "HDR", active: appState.searchFilters.isHDR) }

                if !appState.searchFilters.isDefault {
                    Button("Reset") {
                        appState.searchFilters = YouTubeSearchFilterOptions()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    private func filterChip(title: String, active: Bool) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(active ? Color.orange.opacity(0.24) : Color.white.opacity(0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(active ? Color.orange : Color.white.opacity(0.12), lineWidth: 1))
            .foregroundStyle(active ? .orange : .primary)
    }
}

/// Explore / Trending destinations sheet.
struct IOSExploreSheetView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(YouTubeExploreDestination.allCases) { destination in
                    Button {
                        appState.openExplore(destination, webSession: webSession)
                        dismiss()
                    } label: {
                        Label(destination.rawValue, systemImage: destination.systemImage)
                            .font(.body.weight(.medium))
                            .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Explore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(appState.themePreference.preferredColorScheme)
    }
}

/// Native "You" Library, Privacy, Wellness & Settings hub on iPhone & iPad.
struct IOSYouHubView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager
    @ObservedObject var filterManager: FilterListManager

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: appState.isIncognito ? "eyeglasses" : "person.crop.circle.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(appState.isIncognito ? .orange : .red)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(appState.isIncognito ? "You're Incognito" : "YouTube Account")
                            .font(.headline)
                        Text(appState.subscribedChannels.isEmpty ? "Sign in to sync Subscriptions & Library" : "\(appState.subscribedChannels.count) subscribed channels synced")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !appState.isIncognito {
                        Button("Sign In") {
                            webSession.openGoogleSignIn()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)

                Toggle(isOn: Binding(
                    get: { appState.isIncognito },
                    set: { webSession.toggleIncognito($0) }
                )) {
                    Label("Turn On Incognito Mode", systemImage: "eyeglasses")
                }
            }

            Section("Library & Playlists") {
                ForEach(appState.playlists) { item in
                    Button {
                        appState.openSidebarLink(item, webSession: webSession)
                    } label: {
                        Label(item.title, systemImage: "play.square.stack")
                    }
                }
                Button {
                    appState.selectTab(.you, webSession: webSession)
                } label: {
                    Label("Open Full YouTube Library Page", systemImage: "safari")
                }
            }

            Section("Brave Shield Protection") {
                Button {
                    appState.isBraveShieldSheetPresented = true
                } label: {
                    HStack {
                        Label("Brave Shields & Adblock", systemImage: filterManager.preferences.coreAdsEnabled ? "shield.checkered" : "shield.slash")
                            .foregroundStyle(filterManager.preferences.coreAdsEnabled ? .orange : .secondary)
                        Spacer()
                        Text(filterManager.preferences.coreAdsEnabled ? "ON (\(filterManager.stats.networkRuleCount + filterManager.stats.cosmeticSelectorCount))" : "OFF")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Player, Theme & Wellness") {
                Picker("Theme", selection: $appState.themePreference) {
                    ForEach(AppState.IOSThemePreference.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                Picker("Double-Tap Seek", selection: $appState.doubleTapSeekSeconds) {
                    ForEach([5.0, 10.0, 15.0, 30.0, 60.0], id: \.self) { sec in
                        Text("\(Int(sec)) seconds").tag(sec)
                    }
                }
                Toggle("Ambient Mode Lighting", isOn: $appState.ambientModeEnabled)
                Toggle("Restricted Mode", isOn: Binding(
                    get: { appState.restrictedModeEnabled },
                    set: { webSession.toggleRestrictedMode($0) }
                ))
                Picker("Break Reminder", selection: $appState.dailyWatchReminderMinutes) {
                    Text("Off").tag(0)
                    Text("Every 30 min").tag(30)
                    Text("Every 60 min").tag(60)
                    Text("Every 120 min").tag(120)
                }
                HStack {
                    Label("Session Time Watched", systemImage: "hourglass")
                    Spacer()
                    Text(formattedWatchDuration(appState.sessionWatchSeconds))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(appState.themePreference.canvasColor)
    }

    private func formattedWatchDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let mins = total / 60
        let hrs = mins / 60
        if hrs > 0 {
            return "\(hrs)h \(mins % 60)m"
        }
        return "\(mins)m \(total % 60)s"
    }
}

/// Compact accessory control bar above the full-bleed Watch player on iOS & iPadOS
/// providing instant Speed, Hold-2x, Seek +/-N sec, Lock Screen, CC, Stats, AirPlay, PiP & Mini-Player.
struct IOSPlayerControlStrip: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager
    @State private var preHoldRate: Double = 1.0
    @State private var isHolding2x: Bool = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button {
                    webSession.dockMiniPlayer()
                } label: {
                    Label("Mini-Player", systemImage: "chevron.down")
                }

                Button {
                    appState.triggerHaptic(.light)
                    webSession.seekPlayer(by: -appState.doubleTapSeekSeconds)
                } label: {
                    Label("-\(Int(appState.doubleTapSeekSeconds))s", systemImage: "gobackward.\(seekIconSuffix)")
                }

                Button {
                    appState.triggerHaptic(.light)
                    webSession.togglePlayPause()
                } label: {
                    Image(systemName: appState.isPlaying ? "pause.fill" : "play.fill")
                }

                Button {
                    appState.triggerHaptic(.light)
                    webSession.seekPlayer(by: appState.doubleTapSeekSeconds)
                } label: {
                    Label("+\(Int(appState.doubleTapSeekSeconds))s", systemImage: "goforward.\(seekIconSuffix)")
                }

                Menu {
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
                } label: {
                    Label(String(format: "%gx", appState.playbackSpeed), systemImage: "speedometer")
                }

                Text(isHolding2x ? "2x Playing" : "Hold 2x")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(isHolding2x ? Color.red : Color.white.opacity(0.1), in: Capsule())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                if !isHolding2x {
                                    isHolding2x = true
                                    preHoldRate = appState.playbackSpeed
                                    webSession.setPlaybackSpeed(2.0)
                                }
                            }
                            .onEnded { _ in
                                isHolding2x = false
                                webSession.setPlaybackSpeed(preHoldRate)
                            }
                    )

                Button {
                    webSession.toggleCaptions()
                } label: {
                    Image(systemName: appState.captionsEnabled ? "captions.bubble.fill" : "captions.bubble")
                }

                Button {
                    appState.triggerHaptic(.medium)
                    appState.isPlayerLocked.toggle()
                } label: {
                    Image(systemName: appState.isPlayerLocked ? "lock.fill" : "lock.open")
                        .foregroundStyle(appState.isPlayerLocked ? .orange : .white)
                }

                Button {
                    webSession.toggleStatsForNerds()
                } label: {
                    Image(systemName: "chart.bar.xaxis")
                }

                AirPlayPickerButton(tintColor: .white)
                    .frame(width: 28, height: 28)

                Button {
                    webSession.togglePiP()
                } label: {
                    Image(systemName: appState.isPiPActive ? "pip.exit" : "pip.enter")
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .buttonStyle(.bordered)
            .tint(.white.opacity(0.15))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(appState.themePreference.canvasColor)
    }

    private var seekIconSuffix: String {
        let secs = Int(appState.doubleTapSeekSeconds)
        if [5, 10, 15, 30].contains(secs) {
            return "\(secs)"
        }
        return "30"
    }
}

/// Compact iPhone-style docked bottom Mini-Player bar right above the bottom Tab Bar.
struct IOSCompactDockedMiniBar: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Color.black
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.red)
            }
            .frame(width: 68, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(appState.activeVideoTitle.isEmpty ? "Playing Video" : appState.activeVideoTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.white)
                if !appState.activeChannelName.isEmpty {
                    Text(appState.activeChannelName)
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button {
                appState.triggerHaptic(.light)
                webSession.togglePlayPause()
            } label: {
                Image(systemName: appState.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)

            Button {
                webSession.dismissMiniPlayer()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider().opacity(0.25)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            webSession.expandMiniPlayer()
        }
    }
}

/// Top minimalist header bar for iPadOS matching the screenshot:
/// YouTube badge on the left; subtle Back/Forward, AirPlay, Brave Shield badge, and Search icon on the right.
struct IPadTopChromeBar: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager
    @ObservedObject var filterManager: FilterListManager

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                if appState.canGoBack {
                    Button {
                        appState.triggerHaptic(.light)
                        webSession.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }

                // Glossy red YouTube play mark + bold YouTube title
                HStack(spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 1.0, green: 0.14, blue: 0.2), Color(red: 0.82, green: 0.04, blue: 0.12)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 28, height: 20)
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    Text("YouTube")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .tracking(-0.4)
                        .foregroundStyle(.white)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    appState.triggerHaptic(.light)
                    appState.selectTab(.home, webSession: webSession)
                }

                if appState.isIncognito {
                    Label("Incognito", systemImage: "eyeglasses")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.orange.opacity(0.2), in: Capsule())
                        .foregroundStyle(.orange)
                }
            }

            Spacer()

            HStack(spacing: 16) {
                if appState.hasActiveVideo && !appState.isViewingPlayer {
                    Button {
                        webSession.expandMiniPlayer()
                    } label: {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                }

                AirPlayPickerButton(tintColor: .white)
                    .frame(width: 24, height: 24)

                Button {
                    appState.triggerHaptic(.light)
                    appState.isBraveShieldSheetPresented = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: filterManager.preferences.coreAdsEnabled ? "shield.checkered" : "shield.slash")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(filterManager.preferences.coreAdsEnabled ? .orange : .secondary)
                        if filterManager.preferences.coreAdsEnabled {
                            Text("\(max(1, filterManager.stats.networkRuleCount + filterManager.stats.cosmeticSelectorCount))")
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    appState.triggerHaptic(.light)
                    webSession.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .buttonStyle(.plain)

                Button {
                    appState.triggerHaptic(.light)
                    appState.isSearchPresented = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(appState.themePreference.canvasColor)
    }
}

/// Floating transparent Liquid Glass pill dock centered at the bottom edge of iPadOS
/// (replaces the sidebar completely: Home, Shorts, Quick Explore/Create (+), Subscriptions, You).
struct IPadFloatingGlassTabDock: View {
    @ObservedObject var appState: AppState
    @ObservedObject var webSession: WebSessionManager

    var body: some View {
        HStack(spacing: 8) {
            dockButton(
                systemImage: (appState.selectedTab == .home && appState.activeExploreDestination == nil) ? "house.fill" : "house",
                isSelected: appState.selectedTab == .home && appState.activeExploreDestination == nil
            ) {
                appState.selectTab(.home, webSession: webSession)
            }

            dockButton(
                systemImage: appState.selectedTab == .shorts ? "play.square.stack.fill" : "play.square.stack",
                isSelected: appState.selectedTab == .shorts
            ) {
                appState.selectTab(.shorts, webSession: webSession)
            }

            dockButton(
                systemImage: "plus",
                isSelected: appState.isExploreSheetPresented || appState.activeExploreDestination != nil
            ) {
                appState.isExploreSheetPresented = true
            }

            dockButton(
                systemImage: appState.selectedTab == .subscriptions ? "rectangle.stack.person.crop.fill" : "rectangle.stack.person.crop",
                isSelected: appState.selectedTab == .subscriptions
            ) {
                appState.selectTab(.subscriptions, webSession: webSession)
            }

            Button {
                appState.triggerHaptic(.light)
                appState.isAccountSheetPresented = true
            } label: {
                ZStack {
                    if appState.isAccountSheetPresented {
                        Capsule()
                            .fill(Color.white.opacity(0.18))
                    }
                    Image(systemName: appState.isIncognito ? "eyeglasses" : "person.crop.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(appState.isIncognito ? .orange : .white)
                }
                .frame(width: 50, height: 38)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            ZStack {
                Capsule()
                    .fill(.ultraThinMaterial)
                Capsule()
                    .fill(Color.black.opacity(0.24))
            }
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.36), .white.opacity(0.1), .white.opacity(0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
        )
        .shadow(color: .black.opacity(0.42), radius: 18, x: 0, y: 8)
    }

    private func dockButton(systemImage: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            appState.triggerHaptic(.light)
            action()
        } label: {
            ZStack {
                if isSelected {
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                }
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.75))
            }
            .frame(width: 50, height: 38)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
#endif
