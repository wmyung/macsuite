// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AIPlaylistSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = AIPlaylistService.shared
    @ObservedObject private var voice = AIDJVoiceService.shared
    @ObservedObject private var locationService = MacSuiteLocationService.shared

    @AppStorage(DefaultsKey.aiPlaylistPreferredEngine) private var engineRaw = AIPlaylistEngineChoice.auto.rawValue
    @AppStorage(DefaultsKey.aiPlaylistOllamaModel) private var ollamaModel = ""
    @AppStorage(DefaultsKey.aiPlaylistTrackCount) private var trackCount = 15
    @AppStorage(DefaultsKey.aiPlaylistDJHostPrompt) private var djHostingPrompt = ""

    @State private var keyword = ""
    @State private var directURLText = ""
    @State private var directURLIncludePlaylist = false
    @State private var continueNote = ""
    @State private var postcardNickname = ""
    @State private var postcardStory = ""
    @State private var postcardSong = ""
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var newFolderName = ""
    @State private var showFavoritesList = true
    @State private var expandedFolderIDs: Set<UUID> = []
    @State private var folderPromptTrack: AIPlaylistTrack?
    @State private var quickNewFolderName = ""
    @State private var showQuickNewFolderSheet = false
    @State private var renamingFolder: AIPlaylistFolder?
    @State private var renameFolderDraft = ""

    private var strings: AIPlaylistStrings { FeatureStrings.aiPlaylistDJ(l10n.language) }
    private var engineChoice: AIPlaylistEngineChoice { AIPlaylistEngineChoice.sanitized(engineRaw) }

    var body: some View {
        let isKo = l10n.language == .ko
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(strings.hubDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if service.activeCrisisBanner {
                    crisisSupportBanner(isKo: isKo)
                }

                generatorCard(isKo: isKo)

                directURLCard(isKo: isKo)

                if service.currentTrack != nil || !service.tracks.isEmpty
                    || (service.djModeEnabled && (service.isDJSpeaking || !service.activeDJSubtitle.isEmpty)) {
                    nowPlayingCard(isKo: isKo)
                }

                AIDJListenTogetherCardView(strings: strings)

                if service.djModeEnabled {
                    voiceDJCard(isKo: isKo)
                    postcardCard(isKo: isKo)
                }
                queueCard(isKo: isKo)
                favoritesAndFoldersCard(isKo: isKo)
                savedPlaylistsCard(isKo: isKo)

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(strings.noticeCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            service.refreshEngineAvailability()
            if keyword.isEmpty && !service.lastKeyword.isEmpty {
                keyword = service.lastKeyword
            }
        }
        .sheet(isPresented: $showQuickNewFolderSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text(isKo ? "새 분류 폴더 만들기" : "Create New Folder")
                    .font(.headline)
                if let pending = folderPromptTrack {
                    Text(pending.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                TextField(isKo ? "예: 새벽 재즈, 드라이브, 집중용" : "e.g. Late Night Jazz, Focus, Drive", text: $quickNewFolderName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitQuickNewFolder() }
                HStack {
                    Spacer()
                    Button(isKo ? "취소" : "Cancel") {
                        showQuickNewFolderSheet = false
                        quickNewFolderName = ""
                        folderPromptTrack = nil
                    }
                    Button(isKo ? "만들고 추가" : "Create & Add") {
                        commitQuickNewFolder()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(quickNewFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
            .frame(width: 340)
        }
        .sheet(item: $renamingFolder) { folder in
            VStack(alignment: .leading, spacing: 12) {
                Text(isKo ? "폴더 이름 변경" : "Rename Folder")
                    .font(.headline)
                TextField(isKo ? "새 폴더 이름" : "New folder name", text: $renameFolderDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitRenameFolder(folder) }
                HStack {
                    Spacer()
                    Button(isKo ? "취소" : "Cancel") {
                        renamingFolder = nil
                        renameFolderDraft = ""
                    }
                    Button(isKo ? "저장" : "Save") {
                        commitRenameFolder(folder)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(renameFolderDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
            .frame(width: 320)
        }
    }

    // MARK: - Persistent Crisis Support Banner

    private func crisisSupportBanner(isKo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "heart.text.square.fill")
                    .font(.title3)
                    .foregroundStyle(.red)
                Text(strings.crisisHelpTitle)
                    .font(.headline)
                Spacer()
                Button(isKo ? "닫기" : "Dismiss") {
                    service.dismissCrisisBanner()
                }
                .controlSize(.small)
            }
            Text(strings.crisisHelpBody)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.red.opacity(0.32), lineWidth: 1)
        )
    }

    // MARK: - Keyword & Engine Generator Card

    private func generatorCard(isKo: Bool) -> some View {
        let presets = isKo ? AIPlaylistSupport.moodPresetsKo : AIPlaylistSupport.moodPresetsEn
        return SettingsCard(title: strings.keywordSection) {
            HStack(spacing: 8) {
                TextField(strings.keywordPlaceholder, text: $keyword)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { startGeneration() }

                if service.generationState.isBusy {
                    Button(strings.stopGeneratingButton) {
                        service.cancelGeneration()
                    }
                } else {
                    Button(strings.generateButton) {
                        startGeneration()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            // Curated quick mood chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(presets, id: \.self) { chip in
                        Button {
                            keyword = chip
                            startGeneration()
                        } label: {
                            Text(chip)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.11), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(service.generationState.isBusy)
                    }
                }
            }

            Divider()

            SettingsRow(symbol: "cpu", title: strings.engineLabel) {
                Picker("", selection: $engineRaw) {
                    ForEach(AIPlaylistEngineChoice.allCases) { choice in
                        Text(choice.label(korean: isKo)).tag(choice.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(minWidth: 250, maxWidth: 330)
            }

            // Live availability indicator strip
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    availabilityPills(isKo: isKo)
                    Spacer(minLength: 4)
                    refreshEnginesButton(isKo: isKo)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        availabilityPill("Codex", ready: service.availability.codexInstalled)
                        availabilityPill("Claude", ready: service.availability.claudeInstalled)
                        Spacer()
                        refreshEnginesButton(isKo: isKo)
                    }
                    HStack(spacing: 8) {
                        availabilityPill(isKo ? "Apple 로컬 AI" : "Apple AI", ready: service.availability.appleOnDeviceAvailable)
                        availabilityPill(
                            service.availability.ollamaRunning ? "Ollama (\(service.availability.ollamaModels.count))" : "Ollama",
                            ready: service.availability.ollamaRunning
                        )
                    }
                }
            }

            if engineChoice == .ollama {
                SettingsRow(
                    symbol: "terminal",
                    title: strings.ollamaModelLabel,
                    caption: service.availability.ollamaRunning
                        ? (isKo ? "로컬 127.0.0.1:11434에서 감지된 모델" : "Detected from local 127.0.0.1:11434")
                        : (isKo ? "Ollama가 실행 중이지 않습니다 (ollama serve 실행 후 새로고침)" : "Ollama not running (start ollama serve then refresh)")
                ) {
                    if !service.availability.ollamaModels.isEmpty {
                        Picker("", selection: $ollamaModel) {
                            Text(isKo ? "자동 선택 (\(service.availability.ollamaModels.first ?? ""))" : "Auto (\(service.availability.ollamaModels.first ?? ""))")
                                .tag("")
                            ForEach(service.availability.ollamaModels, id: \.self) { m in
                                Text(m).tag(m)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 200)
                    } else {
                        TextField("qwen2.5:3b", text: $ollamaModel)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                    }
                }
            }

            SettingsRow(
                symbol: "music.note.list",
                title: strings.trackCountLabel,
                caption: trackCount >= 12
                    ? (isKo ? "첫 5곡을 먼저 빠르게 재생하고 나머지를 백그라운드에서 이어서 채웁니다." : "Starts playing the first 5 tracks right away while filling the rest in parallel.")
                    : nil
            ) {
                Picker("", selection: $trackCount) {
                    Text("10").tag(10)
                    Text("15").tag(15)
                    Text("20").tag(20)
                    Text("30").tag(30)
                    Text("50").tag(50)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }

            Divider()

            SettingsRow(
                symbol: service.djModeEnabled ? "waveform.and.mic" : "music.note",
                title: strings.djModeToggleLabel,
                caption: service.djModeEnabled ? strings.djModeOnCaption : strings.djModeOffCaption
            ) {
                Toggle(strings.djModeToggleLabel, isOn: $service.djModeEnabled)
                    .labelsHidden()
            }

            generationStatusBanner(isKo: isKo)
        }
    }

    // MARK: - Direct YouTube URL Background Player & Queue Importer

    private func directURLCard(isKo: Bool) -> some View {
        let parsedTarget = AIPlaylistSupport.parseYouTubeURL(directURLText)
        let isValidURL = (parsedTarget != nil)
        let urlBadgeText: String? = {
            guard let parsedTarget else { return nil }
            switch parsedTarget {
            case .video:
                return isKo ? "단일 영상 주소 감지됨" : "Single video URL detected"
            case .playlist:
                return isKo ? "재생목록 주소 감지됨" : "Playlist URL detected"
            case .videoInPlaylist:
                return isKo ? "영상 + 재생목록 주소 감지됨" : "Video + playlist URL detected"
            }
        }()

        return SettingsCard(title: strings.directURLSection) {
            Text(isKo
                 ? "플레이리스트를 생성하지 않아도 유튜브 주소를 바로 백그라운드에서 재생하거나, 해당 곡·주소의 재생목록만 목록에 추가할 수 있습니다."
                 : "Play any YouTube video or playlist directly in the background without generating an AI playlist, or add just that song or playlist to your queue.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                TextField(strings.directURLPlaceholder, text: $directURLText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        triggerDirectURL(mode: .playNow)
                    }

                if service.isLoadingDirectURL {
                    ProgressView().controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                if let badge = urlBadgeText {
                    Label(badge, systemImage: parsedTarget?.hasPlaylist == true ? "list.bullet.rectangle" : "play.rectangle.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.11), in: Capsule())
                }

                if case .videoInPlaylist = parsedTarget {
                    Picker("", selection: $directURLIncludePlaylist) {
                        Text(isKo ? "이 곡만" : "This song only").tag(false)
                        Text(isKo ? "주소의 재생목록" : "URL playlist").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 190)
                }

                Spacer(minLength: 4)

                Button(strings.directURLAddButton) {
                    triggerDirectURL(mode: .appendToPlaylist)
                }
                .controlSize(.small)
                .disabled(!isValidURL || service.isLoadingDirectURL)

                Button(strings.directURLPlayNowButton) {
                    triggerDirectURL(mode: .playNow)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!isValidURL || service.isLoadingDirectURL)
            }
        }
    }

    private func triggerDirectURL(mode: AIPlaylistService.YouTubeURLActionMode) {
        let trimmed = directURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = AIPlaylistSupport.parseYouTubeURL(trimmed) else { return }
        let includePlaylist: Bool
        switch target {
        case .video:
            includePlaylist = false
        case .playlist:
            includePlaylist = true
        case .videoInPlaylist:
            includePlaylist = directURLIncludePlaylist
        }
        service.playOrAddYouTubeURL(trimmed, mode: mode, includePlaylistIfPresent: includePlaylist)
        directURLText = ""
    }

    @ViewBuilder
    private func availabilityPills(isKo: Bool) -> some View {
        availabilityPill("Codex", ready: service.availability.codexInstalled)
        availabilityPill("Claude", ready: service.availability.claudeInstalled)
        availabilityPill(isKo ? "Apple 로컬 AI" : "Apple AI", ready: service.availability.appleOnDeviceAvailable)
        availabilityPill(
            service.availability.ollamaRunning ? "Ollama (\(service.availability.ollamaModels.count))" : "Ollama",
            ready: service.availability.ollamaRunning
        )
    }

    private func refreshEnginesButton(isKo: Bool) -> some View {
        Button {
            service.refreshEngineAvailability()
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .help(isKo ? "AI 및 음성 엔진 상태 새로고침" : "Refresh AI & voice engine availability")
    }

    private func availabilityPill(_ label: String, ready: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(ready ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 6, height: 6)
            Text(label)
                .font(.caption2)
                .foregroundStyle(ready ? .primary : .secondary)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.secondary.opacity(0.08), in: Capsule())
    }

    @ViewBuilder
    private func generationStatusBanner(isKo: Bool) -> some View {
        switch service.generationState {
        case .idle:
            EmptyView()
        case let .curating(engineLabel):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(isKo ? "\(engineLabel) 엔진으로 맞춤 선곡 목록 생성 중…" : "Curating tracks with \(engineLabel)…")
                        .font(.caption.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                ProgressView().progressViewStyle(.linear)
            }
            .padding(9)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case let .resolving(resolved, total, engineLabel):
            let frac = total > 0 ? min(max(Double(resolved) / Double(total), 0), 1) : 0
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(isKo
                         ? "\(engineLabel) 선곡 · YouTube 정밀 매칭 중 (\(resolved) / \(total))"
                         : "\(engineLabel) curated · resolving YouTube tracks (\(resolved) / \(total))")
                        .font(.caption.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Text("\(Int((frac * 100).rounded()))%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: true, vertical: false)
                }
                ProgressView(value: frac).progressViewStyle(.linear)
            }
            .padding(9)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case let .failed(reason):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .padding(9)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    // MARK: - Now Playing Hero Card

    private func nowPlayingCard(isKo: Bool) -> some View {
        let track = service.currentTrack ?? service.tracks.first
        let isPlaying = (service.playbackState == .playing)
        let isLoading = (service.playbackState == .loading)
        let effectiveDuration = max(service.durationSeconds, Double(track?.durationSeconds ?? 0), 1)
        let displayedTime = isScrubbing ? scrubValue : service.currentTimeSeconds

        return SettingsCard(title: strings.nowPlayingSection) {
            // Live DJ Speech Subtitle Banner (shown only when DJ mode is enabled)
            if service.djModeEnabled && (service.isDJSpeaking || !service.activeDJSubtitle.isEmpty) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: service.isDJSpeaking ? "waveform.circle.fill" : "quote.bubble.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(service.activeDJSpeakerName.isEmpty ? "DJ" : service.activeDJSpeakerName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                            if service.isDJSpeaking {
                                Text(isKo ? "멘트 진행 중" : "On air")
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.16), in: Capsule())
                            }
                        }
                        Text(service.activeDJSubtitle)
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    if service.isDJSpeaking {
                        Button(strings.skipDJTalkButton) {
                            service.skipDJTalk()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(10)
                .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let track {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.secondary.opacity(0.14))
                        if let thumbStr = track.thumbnailURL, let url = URL(string: thumbStr) {
                            AsyncImage(url: url) { phase in
                                if let img = phase.image {
                                    img.resizable().scaledToFill()
                                } else {
                                    Image(systemName: "music.note")
                                        .font(.title2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Image(systemName: "music.note")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 96, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if !service.lastEngineDetail.isEmpty {
                                Text(service.lastEngineDetail)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                            }
                            if service.djModeEnabled && voice.engineKind != .off {
                                Text(voice.engineKind.shortBadge(korean: isKo))
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.14), in: Capsule())
                            }
                            if let idx = service.currentTrackIndex {
                                Text("#\(idx + 1) / \(service.tracks.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(track.title)
                            .font(.headline)
                            .lineLimit(1)
                        Text(track.artist.isEmpty ? track.channel : track.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if service.djModeEnabled, let reason = track.reason, !reason.isEmpty {
                            Text(reason)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(2)
                        }
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Button {
                            service.toggleFavorite(track)
                        } label: {
                            Image(systemName: service.isFavorited(track) ? "heart.fill" : "heart")
                                .foregroundStyle(service.isFavorited(track) ? Color.pink : Color.secondary)
                        }
                        .controlSize(.small)
                        .help(isKo ? "하트 표시 (모아듣기에 추가/해제)" : "Like song (add/remove from Liked Songs)")

                        folderAssignMenu(for: track, isKo: isKo, compact: false)

                        Button {
                            if let url = URL(string: track.watchURLString) {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            Image(systemName: "play.rectangle")
                        }
                        .controlSize(.small)
                        .help(strings.openOnYouTubeButton)

                        if AppFeature.youtubeDownloader.isAvailable {
                            Button {
                                service.sendTrackToDownloader(track)
                            } label: {
                                Image(systemName: "arrow.down.circle")
                            }
                            .controlSize(.small)
                            .help(strings.sendToDownloaderButton)
                        }
                    }
                }

                // Scrubber bar
                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { min(displayedTime, effectiveDuration) },
                            set: { newVal in
                                scrubValue = newVal
                            }
                        ),
                        in: 0...effectiveDuration,
                        onEditingChanged: { editing in
                            isScrubbing = editing
                            if !editing {
                                service.seek(to: scrubValue)
                            }
                        }
                    )
                    .disabled(service.isDJSpeaking)
                    HStack {
                        Text(formatClock(displayedTime))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(formatClock(effectiveDuration))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                // Transport + Volume
                HStack(spacing: 14) {
                    Button { service.toggleShuffle() } label: {
                        Image(systemName: "shuffle")
                            .foregroundStyle(service.shuffleEnabled ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(isKo ? "셔플" : "Shuffle")

                    Button { service.previousTrack() } label: {
                        Image(systemName: "backward.fill").font(.callout)
                    }
                    .buttonStyle(.borderless)

                    Button { service.togglePlayPause() } label: {
                        if isLoading {
                            ProgressView().controlSize(.small).frame(width: 24, height: 24)
                        } else {
                            Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.title)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .buttonStyle(.plain)

                    Button { service.nextTrack() } label: {
                        Image(systemName: "forward.fill").font(.callout)
                    }
                    .buttonStyle(.borderless)

                    Button { service.toggleRepeatAll() } label: {
                        Image(systemName: "repeat")
                            .foregroundStyle(service.repeatAllEnabled ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(isKo ? "전체 반복" : "Repeat all")

                    Button { service.stopPlaybackOnly() } label: {
                        Image(systemName: "stop.fill").font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help(isKo ? "정지" : "Stop")

                    Spacer()

                    Image(systemName: service.volume <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { Double(service.volume) },
                            set: { service.volume = Float($0) }
                        ),
                        in: 0...1
                    )
                    .frame(width: 110)
                }

                if isLoading && !service.loadingHint.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(service.loadingHint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let note = service.djNotice, !note.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill").foregroundStyle(Color.accentColor)
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                    }
                    .padding(8)
                    .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if case let .failed(err) = service.playbackState {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if service.needsYTDLPUpdate {
                            Button {
                                service.updateYTDLPAndRetry()
                            } label: {
                                if service.isUpdatingYTDLP {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.mini)
                                        Text(isKo ? "yt-dlp 업데이트 중…" : "Updating yt-dlp…")
                                    }
                                } else {
                                    Text(isKo ? "yt-dlp 엔진 업데이트 후 다시 재생" : "Update yt-dlp & Retry")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(service.isUpdatingYTDLP)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    // MARK: - Local Dual-Engine Voice DJ Card

    private func voiceDJCard(isKo: Bool) -> some View {
        SettingsCard(title: strings.voiceDJSection) {
            djHostingPromptEditor(isKo: isKo)

            Divider()

            SettingsRow(
                symbol: "waveform.and.mic",
                title: strings.voiceEngineLabel,
                caption: isKo
                    ? "Supertonic-3는 초경량 CPU 모델(라디오 DJ·힐링·취향별 30종 스타일 JSON 지원), OmniVoice 0.6B는 Apple Silicon에서 3~10초 샘플로 즉시 보이스 클로닝을 지원합니다."
                    : "Supertonic-3 runs lightweight CPU voice styles (30 curated radio, storytelling & original JSON styles); OmniVoice 0.6B runs on Apple Silicon MLX with instant 3-10s cloning."
            ) {
                Picker("", selection: Binding(
                    get: { voice.engineKind },
                    set: { nextEngine in
                        voice.engineKind = nextEngine
                        guard voice.installingEngine == nil else { return }
                        if nextEngine == .supertonic3, !voice.status.supertonicInstalled {
                            voice.installEngine(.supertonic3)
                        } else if nextEngine == .omnivoice,
                                  AIDJVoiceService.isNativeAppleSilicon,
                                  !voice.status.omnivoiceInstalled {
                            voice.installEngine(.omnivoice)
                        }
                    }
                )) {
                    ForEach(AIDJVoiceEngineKind.allCases) { kind in
                        Text(kind.label(korean: isKo)).tag(kind)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(minWidth: 250, maxWidth: 340)
            }

            // Runtime installation rows (Supertonic-3 & OmniVoice 0.6B)
            VStack(spacing: 8) {
                engineRuntimeRow(
                    engine: .supertonic3,
                    installed: voice.status.supertonicInstalled,
                    diskBytes: voice.status.supertonicDiskBytes,
                    supported: true,
                    detail: isKo ? "초경량 ONNX (~400MB) · CPU 고속 · 30종 보이스 스타일 + JSON 내보내기" : "Lightweight ONNX (~400 MB) · Fast CPU · 30 voice styles + JSON export",
                    isKo: isKo
                )
                engineRuntimeRow(
                    engine: .omnivoice,
                    installed: voice.status.omnivoiceInstalled,
                    diskBytes: voice.status.omnivoiceDiskBytes,
                    supported: AIDJVoiceService.isNativeAppleSilicon,
                    detail: AIDJVoiceService.isNativeAppleSilicon
                        ? (isKo ? "Apple Silicon MLX (~1.2GB) · 내 음성 샘플 즉시 클로닝" : "Apple Silicon MLX (~1.2 GB) · Instant cloning from local sample")
                        : (isKo ? "Apple Silicon(arm64) 네이티브 환경에서만 지원됩니다." : "Requires native Apple Silicon (arm64)."),
                    isKo: isKo
                )
            }

            if voice.installingEngine != nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(voice.installProgressText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(isKo ? "취소" : "Cancel") {
                        voice.cancelInstall()
                    }
                    .controlSize(.small)
                }
                .padding(8)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if !voice.status.installerAvailable && !voice.status.supertonicInstalled && !voice.status.omnivoiceInstalled {
                Text(isKo
                     ? "로컬 보이스 엔진을 설치하려면 uv 또는 Python 3.11+가 필요합니다 (`brew install uv`)."
                     : "Installing local voice runtimes requires uv or Python 3.11+ (`brew install uv`).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if voice.engineKind != .off {
                Divider()

                SettingsRow(symbol: "person.2", title: strings.voiceDuoModeLabel) {
                    Toggle(strings.voiceDuoModeLabel, isOn: $voice.castConfig.duoMode)
                        .labelsHidden()
                }

                SettingsRow(symbol: "sparkles", title: strings.voiceOpeningIntroLabel) {
                    Toggle(strings.voiceOpeningIntroLabel, isOn: $voice.castConfig.speakOpeningIntro)
                        .labelsHidden()
                }

                SettingsRow(symbol: "text.bubble", title: strings.voiceBetweenTracksLabel) {
                    Toggle(strings.voiceBetweenTracksLabel, isOn: $voice.castConfig.speakBetweenTracks)
                        .labelsHidden()
                }

                if voice.castConfig.speakBetweenTracks {
                    let intervalBinding = Binding<Int>(
                        get: { voice.castConfig.clampedCommentaryInterval },
                        set: { voice.castConfig.commentaryIntervalTracks = min(max($0, AIDJVoiceCastConfig.minCommentaryInterval), AIDJVoiceCastConfig.maxCommentaryInterval) }
                    )
                    SettingsRow(
                        symbol: "music.note.list",
                        title: strings.voiceCommentaryIntervalLabel,
                        caption: strings.voiceCommentaryIntervalCaption
                    ) {
                        HStack(spacing: 8) {
                            Picker("", selection: intervalBinding) {
                                Text(isKo ? "매 곡 (1곡)" : "Every song (1)").tag(1)
                                ForEach(2...AIDJVoiceCastConfig.maxCommentaryInterval, id: \.self) { count in
                                    Text(isKo ? "\(count)곡마다 정리" : "Every \(count) songs").tag(count)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 145)
                        }
                    }

                    SettingsRow(
                        symbol: "cloud.sun",
                        title: strings.voiceDateWeatherLabel,
                        caption: strings.voiceDateWeatherCaption
                    ) {
                        Toggle(strings.voiceDateWeatherLabel, isOn: $voice.castConfig.speakDateAndWeather)
                            .labelsHidden()
                    }

                    SettingsRow(
                        symbol: "sparkles.tv",
                        title: strings.voiceStarNewsLabel
                    ) {
                        HStack(spacing: 8) {
                            Button(strings.playStarNewsNowButton) {
                                service.playStarNewsNow()
                            }
                            .controlSize(.small)
                            .disabled(service.isDJSpeaking)
                            Toggle(strings.voiceStarNewsLabel, isOn: $voice.castConfig.speakStarNews)
                                .labelsHidden()
                        }
                    }

                    if voice.castConfig.speakDateAndWeather || voice.castConfig.speakStarNews {
                        SettingsRow(
                            symbol: "location.circle",
                            title: strings.voiceWeatherCityLabel
                        ) {
                            HStack(spacing: 6) {
                                Picker("", selection: Binding(
                                    get: { voice.castConfig.weatherCityID },
                                    set: { nextCityID in
                                        locationService.cancelPendingDetection()
                                        voice.castConfig.weatherCityID = nextCityID
                                    }
                                )) {
                                    if let detected = locationService.lastResolved {
                                        Text(isKo ? "감지됨: \(detected.nameKo)" : "Detected: \(detected.nameEn)")
                                            .tag("detected")
                                    }
                                    ForEach(AIDJWeatherCity.presets) { city in
                                        Text(city.displayName(korean: isKo)).tag(city.id)
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                                .frame(width: 165)

                                Button {
                                    locationService.detectCurrentLocation(applyGlobally: true)
                                } label: {
                                    if locationService.isDetecting {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "location.fill")
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(isKo ? "현재 위치 자동 감지" : "Detect current location")
                            }
                        }
                    }
                }

                if voice.engineKind == .supertonic3 {
                    Divider()

                    // Curated 2-host radio duo pairings
                    VStack(alignment: .leading, spacing: 6) {
                        Text(isKo ? "추천 라디오 DJ 듀오 조합" : "Curated two-host radio pairings")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(AIDJVoiceStyleCatalog.duoPresets) { duo in
                                    let isActiveDuo = voice.castConfig.duoMode
                                        && voice.castConfig.host1.sanitizedPreset == duo.host1PresetID
                                        && voice.castConfig.host2.sanitizedPreset == duo.host2PresetID
                                    Button {
                                        voice.applyDuoPreset(duo)
                                    } label: {
                                        Text(duo.displayName(korean: isKo))
                                            .font(.caption)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(
                                                isActiveDuo ? Color.accentColor.opacity(0.24) : Color.accentColor.opacity(0.10),
                                                in: Capsule()
                                            )
                                            .overlay(
                                                Capsule()
                                                    .strokeBorder(isActiveDuo ? Color.accentColor : Color.clear, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .help(duo.tagline(korean: isKo))
                                }
                            }
                        }
                    }

                    SettingsRow(
                        symbol: "doc.badge.gearshape",
                        title: strings.voiceStyleCatalogLabel,
                        caption: isKo
                            ? "라디오 DJ 8종 · 스토리텔링 5종 · 취향별 7종 · 기본 10종의 Supertonic 호환 .json 파일을 로컬에 생성해 내보냅니다."
                            : "Generates standard Supertonic-compatible .json style files locally for all 30 curated & original voices."
                    ) {
                        HStack(spacing: 6) {
                            if voice.isExportingStyles {
                                ProgressView().controlSize(.small)
                            }
                            Button(isKo ? "JSON 30종 내보내기…" : "Export 30 JSONs…") {
                                chooseStyleExportFolder()
                            }
                            .controlSize(.small)
                            .disabled(!voice.status.supertonicInstalled || voice.isExportingStyles)

                            Button(isKo ? "프리셋 폴더 열기" : "Open folder") {
                                voice.openOrMaterializePresetStylesFolder()
                            }
                            .controlSize(.small)
                            .disabled(!voice.status.supertonicInstalled || voice.isExportingStyles)
                        }
                    }
                }

                Divider()

                hostProfileEditor(slot: .primary, title: strings.voiceHost1Label, isKo: isKo)

                if voice.castConfig.duoMode {
                    hostProfileEditor(slot: .secondary, title: strings.voiceHost2Label, isKo: isKo)
                }
            }

            if let err = voice.lastError, !err.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(8)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let notice = voice.lastNotice, !notice.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(8)
                .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func djHostingPromptEditor(isKo: Bool) -> some View {
        let trimmed = djHostingPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(strings.djHostingPromptTitle, systemImage: "text.quote")
                    .font(.callout.weight(.semibold))
                Spacer()
                if !trimmed.isEmpty {
                    Text("\(min(trimmed.count, AIPlaylistSupport.maxDJHostingPromptChars))/\(AIPlaylistSupport.maxDJHostingPromptChars)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Button(strings.djHostingPromptClearButton) {
                        djHostingPrompt = ""
                    }
                    .controlSize(.mini)
                }
            }

            Text(strings.djHostingPromptCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField(strings.djHostingPromptPlaceholder, text: $djHostingPrompt, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
                .onChange(of: djHostingPrompt) { _, newValue in
                    if newValue.count > AIPlaylistSupport.maxDJHostingPromptChars {
                        djHostingPrompt = String(newValue.prefix(AIPlaylistSupport.maxDJHostingPromptChars))
                    }
                }

            VStack(alignment: .leading, spacing: 5) {
                Text(strings.djHostingPromptExamplesLabel)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AIPlaylistSupport.djHostingPresets) { preset in
                            let presetPrompt = preset.prompt(korean: isKo)
                            let isSelected = (trimmed == presetPrompt)
                            Button {
                                djHostingPrompt = presetPrompt
                            } label: {
                                Text(preset.label(korean: isKo))
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        isSelected ? Color.accentColor.opacity(0.24) : Color.accentColor.opacity(0.10),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(presetPrompt)
                        }
                    }
                }
            }

            if engineChoice == .youtubeDirect {
                Text(isKo
                     ? "현재 'YouTube 직접 검색' 모드입니다. 진행 방식 프롬프트는 Codex·Claude·Apple 로컬 AI·Ollama 선곡 또는 사연 엽서에서 적용됩니다."
                     : "Direct YouTube Search skips LLM text generation. Hosting prompts apply with Codex, Claude, Apple AI, Ollama, or listener postcards.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func engineRuntimeRow(
        engine: AIDJVoiceEngineKind,
        installed: Bool,
        diskBytes: Int64,
        supported: Bool,
        detail: String,
        isKo: Bool
    ) -> some View {
        let sizeText = diskBytes > 0
            ? ByteCountFormatter.string(fromByteCount: diskBytes, countStyle: .file)
            : nil
        return HStack(spacing: 10) {
            Circle()
                .fill(installed ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(engine.shortBadge(korean: isKo))
                        .font(.callout.weight(.medium))
                    if installed {
                        Text(sizeText.map { isKo ? "설치됨 · \($0)" : "Installed · \($0)" } ?? (isKo ? "설치됨" : "Installed"))
                            .font(.caption2)
                            .foregroundStyle(.green)
                    } else {
                        Text(isKo ? "미설치" : "Not installed")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if installed {
                Button(isKo ? "삭제" : "Remove") {
                    voice.uninstallEngine(engine)
                }
                .controlSize(.small)
                .disabled(voice.installingEngine != nil)
            } else {
                Button(isKo ? "설치" : "Install") {
                    voice.installEngine(engine)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!supported || voice.installingEngine != nil)
            }
        }
        .padding(9)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func hostProfileEditor(slot: AIDJHostSlot, title: String, isKo: Bool) -> some View {
        let profileBinding = Binding<AIDJHostProfile>(
            get: { voice.castConfig.profile(for: slot) },
            set: { voice.castConfig.setProfile($0, for: slot) }
        )
        let transcriptBinding = Binding<String>(
            get: { voice.localAssets.transcript(for: slot) },
            set: { newVal in
                var assets = voice.localAssets
                assets.setSampleTranscript(newVal, for: slot)
                voice.localAssets = assets
            }
        )
        let activeConsentBinding = Binding<Bool>(
            get: {
                if voice.engineKind == .omnivoice {
                    return voice.localAssets.sampleConsent(for: slot)
                }
                return voice.localAssets.customStyleConsent(for: slot)
            },
            set: { newVal in
                var assets = voice.localAssets
                if voice.engineKind == .omnivoice {
                    assets.setSampleConsent(newVal, for: slot)
                } else {
                    assets.setCustomStyleConsent(newVal, for: slot)
                }
                voice.localAssets = assets
            }
        )
        let hasSample = (voice.sampleURL(for: slot) != nil)
        let hasCustomStyle = (voice.customStyleURL(for: slot) != nil)
        let needsConsent = (voice.engineKind == .omnivoice && hasSample) || (voice.engineKind == .supertonic3 && hasCustomStyle)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Spacer()
                Button {
                    voice.speakPreview(for: slot, volume: service.volume)
                } label: {
                    if voice.previewingSlot == slot {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text(isKo ? "합성 중…" : "Synthesizing…")
                        }
                    } else {
                        Label(isKo ? "미리 듣기" : "Preview", systemImage: "play.fill")
                    }
                }
                .controlSize(.small)
                .disabled(!voice.isSelectedEngineReady || voice.previewingSlot != nil)
            }

            let activePreset = profileBinding.wrappedValue.resolvedStylePreset
            let styleDefaultName = activePreset.defaultHostName(korean: isKo)
            let hostNameBinding = Binding<String>(
                get: { voice.castConfig.profile(for: slot).displayName },
                set: { voice.updateHostDisplayName($0, for: slot) }
            )
            let effectiveName = profileBinding.wrappedValue.effectiveDisplayName(
                for: slot,
                korean: isKo,
                useStyleFallback: voice.engineKind == .supertonic3
            )
            HStack(spacing: 10) {
                Text(isKo ? "호스트 이름" : "Name")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .leading)
                TextField(
                    voice.engineKind == .supertonic3 ? styleDefaultName : slot.defaultDisplayName,
                    text: hostNameBinding
                )
                .textFieldStyle(.roundedBorder)
                .frame(width: 140)

                if voice.engineKind == .supertonic3
                    && (profileBinding.wrappedValue.hasCustomDisplayName || effectiveName != styleDefaultName) {
                    Button {
                        voice.resetHostNameToStyleDefault(for: slot)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(isKo
                          ? "선택한 목소리 기본 이름(\(styleDefaultName))으로 복원"
                          : "Reset to voice's default name (\(styleDefaultName))")
                }

                Spacer()

                Text(isKo ? "속도" : "Speed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: profileBinding.speed, in: 0.85...1.25, step: 0.05)
                    .frame(width: 100)
                Text(String(format: "%.2fx", locale: Locale.current, profileBinding.wrappedValue.clampedSpeed))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }

            if voice.engineKind == .supertonic3 {
                let currentPreset = profileBinding.wrappedValue.resolvedStylePreset
                let styleSelectionBinding = Binding<String>(
                    get: { currentPreset.id },
                    set: { newID in
                        voice.applyStylePreset(newID, for: slot)
                    }
                )
                let speedText = String(format: "%.2fx", locale: Locale.current, currentPreset.recommendedSpeed)

                HStack(spacing: 10) {
                    Text(isKo ? "보이스 스타일" : "Voice style")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .leading)
                    Picker("", selection: styleSelectionBinding) {
                        ForEach(AIDJVoiceStyleCategory.allCases) { category in
                            Section(header: Text(category.title(korean: isKo))) {
                                ForEach(AIDJVoiceStyleCatalog.presets(in: category)) { preset in
                                    Text(preset.menuLabel(korean: isKo)).tag(preset.id)
                                }
                            }
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(minWidth: 210, maxWidth: 280)

                    Spacer()

                    if hasCustomStyle {
                        let isCustomStyleConsented = voice.localAssets.customStyleConsent(for: slot)
                        Text(isCustomStyleConsented
                             ? (isKo ? "외부 JSON 적용됨" : "Custom JSON active")
                             : (isKo ? "외부 JSON 대기 중" : "Custom JSON pending consent"))
                            .font(.caption2)
                            .foregroundStyle(isCustomStyleConsented ? Color.green : Color.orange)
                        Button(isKo ? "JSON 삭제" : "Remove JSON") {
                            voice.removeCustomStyle(for: slot)
                        }
                        .controlSize(.small)
                    } else {
                        Button(isKo ? "외부 JSON 불러오기" : "Import JSON") {
                            chooseCustomStyleJSON(for: slot)
                        }
                        .controlSize(.small)
                    }
                }

                let isCustomStyleActive = hasCustomStyle && voice.localAssets.customStyleConsent(for: slot)
                Text(isCustomStyleActive
                     ? (isKo
                        ? "외부 스타일 JSON이 선택되어 내장 프리셋보다 우선 적용되고 있습니다."
                        : "An imported external style JSON is overriding the built-in preset.")
                     : (hasCustomStyle
                        ? (isKo
                           ? "아래 동의 확인란을 체크하기 전까지는 선택한 내장 스타일(\(currentPreset.nameKo))이 사용됩니다."
                           : "Until consent is confirmed below, the selected built-in style (\(currentPreset.nameEn)) stays active.")
                        : (isKo
                           ? "\(currentPreset.taglineKo) · 권장 \(speedText) · 파일명 \(currentPreset.jsonFileName)"
                           : "\(currentPreset.taglineEn) · Rec. \(speedText) · \(currentPreset.jsonFileName)")))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 82)
            } else if voice.engineKind == .omnivoice {
                HStack(spacing: 8) {
                    Text(isKo ? "목소리 샘플" : "Voice sample")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .leading)

                    if hasSample {
                        Text(isKo ? "로컬 WAV 등록됨 (이 Mac 전용)" : "Local WAV saved (on-device)")
                            .font(.caption)
                            .foregroundStyle(.green)
                        Spacer()
                        Button(isKo ? "샘플 변경" : "Replace") {
                            chooseVoiceSample(for: slot)
                        }
                        .controlSize(.small)
                        Button(isKo ? "삭제" : "Delete") {
                            voice.removeVoiceSample(for: slot)
                        }
                        .controlSize(.small)
                    } else {
                        Text(isKo ? "미등록 (기본 중립 음성 사용)" : "None (uses neutral default voice)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(isKo ? "샘플 선택 (3~10초 권장)" : "Choose sample (3-10s rec.)") {
                            chooseVoiceSample(for: slot)
                        }
                        .controlSize(.small)
                    }
                }

                if hasSample {
                    HStack(spacing: 8) {
                        Text(isKo ? "샘플 대본" : "Transcript")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 72, alignment: .leading)
                        TextField(
                            isKo ? "샘플 오디오에서 말한 문장을 그대로 입력 (권장 · 반복/웅얼거림 방지)" : "Exact transcript of the sample (recommended; prevents mumbling)",
                            text: transcriptBinding
                        )
                        .textFieldStyle(.roundedBorder)
                    }
                    if transcriptBinding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(isKo
                             ? "OmniVoice 클로닝은 샘플 대본이 비어 있으면 말끝이 반복되거나 웅얼거릴 수 있습니다. 3~10초 샘플에서 말한 문장을 정확히 입력해 주세요."
                             : "Without a matching transcript, OmniVoice voice cloning can repeat or mumble at the end. Enter the exact spoken words from your 3-10s sample.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 80)
                    }
                }
            }

            if needsConsent {
                Toggle(isOn: activeConsentBinding) {
                    Text(isKo
                         ? "본인 목소리이거나 권리자의 명시적 동의를 받은 로컬 샘플임을 확인합니다."
                         : "I confirm this is my own voice or I have explicit consent to use this local sample.")
                        .font(.caption)
                        .foregroundStyle(activeConsentBinding.wrappedValue ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Listener Story Postcard Card

    private func postcardCard(isKo: Bool) -> some View {
        let trimmedStory = postcardStory.trimmingCharacters(in: .whitespacesAndNewlines)
        return SettingsCard(title: strings.postcardSection) {
            TextField(strings.postcardNicknamePlaceholder, text: $postcardNickname)
                .textFieldStyle(.roundedBorder)

            ZStack(alignment: .topLeading) {
                TextEditor(text: $postcardStory)
                    .font(.callout)
                    .frame(height: 76)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.28), lineWidth: 1)
                    )
                if postcardStory.isEmpty {
                    Text(strings.postcardStoryPlaceholder)
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }

            HStack {
                TextField(strings.postcardSongPlaceholder, text: $postcardSong)
                    .textFieldStyle(.roundedBorder)
                Text("\(min(postcardStory.count, AIDJVoiceSupport.maxLetterStoryChars))/\(AIDJVoiceSupport.maxLetterStoryChars)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
            }

            HStack(spacing: 8) {
                if service.isSubmittingLetter {
                    ProgressView().controlSize(.small)
                    Text(isKo ? "사연과 선곡 준비 중…" : "Preparing postcard…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let queued = service.queuedLetterSummary {
                    Image(systemName: "envelope.badge.fill").foregroundStyle(Color.accentColor)
                    Text(queued)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                let hasCrisisInput = AIDJVoiceSupport.containsCrisisSignal(postcardStory)
                    || AIDJVoiceSupport.containsCrisisSignal(postcardSong)
                Button(strings.postcardQueueButton) {
                    sendPostcard(playImmediately: false)
                }
                .controlSize(.small)
                .disabled(trimmedStory.isEmpty || (service.isSubmittingLetter && !hasCrisisInput))

                Button(strings.postcardPlayNowButton) {
                    sendPostcard(playImmediately: true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(trimmedStory.isEmpty || (service.isSubmittingLetter && !hasCrisisInput))
            }
        }
    }

    // MARK: - Queue Card

    private func queueCard(isKo: Bool) -> some View {
        SettingsCard(title: strings.queueSection) {
            if service.tracks.isEmpty {
                Text(strings.emptyQueueHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack {
                    if !service.playlistTitle.isEmpty {
                        Text(service.playlistTitle)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                    }
                    Text(isKo ? "총 \(service.tracks.count)곡" : "\(service.tracks.count) tracks")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(strings.savePlaylistButton) {
                        service.saveCurrentPlaylist()
                    }
                    .controlSize(.small)
                }

                // "Continue Set" row
                HStack(spacing: 8) {
                    TextField(strings.continueSetPlaceholder, text: $continueNote)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        let note = continueNote
                        continueNote = ""
                        service.continuePlaylist(
                            note: note,
                            engine: engineChoice,
                            additionalCount: 10,
                            preferredOllamaModel: ollamaModel
                        )
                    } label: {
                        if service.isContinuingSet {
                            HStack(spacing: 4) {
                                ProgressView().controlSize(.mini)
                                Text(isKo ? "추가 중…" : "Adding…")
                            }
                        } else {
                            Text(strings.continueSetButton)
                        }
                    }
                    .controlSize(.small)
                    .disabled(service.generationState.isBusy || service.isContinuingSet || service.lastKeyword.isEmpty)
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(service.tracks.enumerated()), id: \.element.id) { idx, track in
                        let isCurrent = (service.currentTrackIndex == idx)
                        HStack(spacing: 8) {
                            Button {
                                service.playTrack(at: idx)
                            } label: {
                                HStack(spacing: 8) {
                                    Group {
                                        if isCurrent && service.playbackState == .playing {
                                            Image(systemName: "waveform")
                                                .foregroundStyle(Color.accentColor)
                                        } else {
                                            Text("\(idx + 1)")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(width: 22)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(track.title)
                                            .font(.callout.weight(isCurrent ? .semibold : .regular))
                                            .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                            .lineLimit(1)
                                        Text(track.artist.isEmpty ? track.channel : track.artist)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if let dur = track.formattedDuration {
                                        Text(dur)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                service.toggleFavorite(track)
                            } label: {
                                Image(systemName: service.isFavorited(track) ? "heart.fill" : "heart")
                                    .font(.caption)
                                    .foregroundStyle(service.isFavorited(track) ? Color.pink : Color.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(isKo ? "하트 표시" : "Like")

                            folderAssignMenu(for: track, isKo: isKo, compact: true)

                            Button {
                                if let url = URL(string: track.watchURLString) {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help(strings.openOnYouTubeButton)

                            Button {
                                service.removeTrack(at: idx)
                            } label: {
                                Image(systemName: "xmark.circle")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            isCurrent ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    }
                }
            }
        }
    }

    // MARK: - Liked Songs & Classification Folders Card

    private func folderAssignMenu(for track: AIPlaylistTrack, isKo: Bool, compact: Bool) -> some View {
        let memberIDs = service.folderIDs(containing: track.id)
        return Menu {
            if !service.folders.isEmpty {
                ForEach(service.folders) { folder in
                    let inFolder = memberIDs.contains(folder.id)
                    Button {
                        if inFolder {
                            service.removeTrack(trackID: track.id, fromFolder: folder.id)
                        } else {
                            service.addTrack(track, toFolder: folder.id)
                        }
                    } label: {
                        Label(folder.name, systemImage: inFolder ? "checkmark.circle.fill" : "folder")
                    }
                }
                Divider()
            }
            Button {
                folderPromptTrack = track
                quickNewFolderName = ""
                showQuickNewFolderSheet = true
            } label: {
                Label(isKo ? "새 폴더 만들어 넣기…" : "New Folder & Add…", systemImage: "folder.badge.plus")
            }
        } label: {
            Image(systemName: memberIDs.isEmpty ? "folder.badge.plus" : "folder.fill")
                .font(compact ? .caption : .body)
                .foregroundStyle(memberIDs.isEmpty ? Color.secondary : Color.accentColor)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(isKo ? "분류 폴더에 넣기" : "Add to folder")
    }

    private func favoritesAndFoldersCard(isKo: Bool) -> some View {
        SettingsCard(title: strings.favoritesFoldersSection) {
            // 1. Hearted Favorites collection
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        showFavoritesList.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: showFavoritesList ? "chevron.down" : "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Image(systemName: "heart.fill")
                                .foregroundStyle(.pink)
                            Text(isKo ? "하트 표시한 곡" : "Liked Songs")
                                .font(.callout.weight(.semibold))
                            Text(isKo ? "\(service.favoriteTracks.count)곡" : "\(service.favoriteTracks.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button(isKo ? "하트 모아듣기" : "Play Liked") {
                        service.playFavoriteTracks(startingAt: 0, shuffle: false)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(service.favoriteTracks.isEmpty)

                    Button {
                        service.playFavoriteTracks(startingAt: 0, shuffle: true)
                    } label: {
                        Image(systemName: "shuffle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(service.favoriteTracks.isEmpty)
                    .help(isKo ? "하트 곡 셔플 재생" : "Shuffle liked songs")
                }

                if service.favoriteTracks.isEmpty {
                    Text(isKo ? "듣고 있는 노래나 재생 목록에서 ♥ 버튼을 누르면 여기에 모여 언제든 한 번에 들을 수 있습니다." : "Tap ♥ on any playing or queued track to collect it here for instant playback.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if showFavoritesList {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(service.favoriteTracks.enumerated()), id: \.element.id) { idx, track in
                            HStack(spacing: 8) {
                                Button {
                                    service.playFavoriteTracks(startingAt: idx, shuffle: false)
                                } label: {
                                    HStack(spacing: 8) {
                                        Text("\(idx + 1)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .frame(width: 18)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(track.title)
                                                .font(.caption.weight(.medium))
                                                .lineLimit(1)
                                            Text(track.artist.isEmpty ? track.channel : track.artist)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                folderAssignMenu(for: track, isKo: isKo, compact: true)

                                Button {
                                    service.toggleFavorite(track)
                                } label: {
                                    Image(systemName: "heart.slash")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help(isKo ? "하트 해제" : "Remove like")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.pink.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }
            }

            Divider()

            // 2. User Classification Folders
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField(isKo ? "새 분류 폴더 이름 (예: 재즈, 운동, 집중)…" : "New folder name (e.g. Jazz, Focus, Drive)…", text: $newFolderName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { createFolderFromField() }
                    Button(isKo ? "폴더 추가" : "Add Folder") {
                        createFolderFromField()
                    }
                    .controlSize(.small)
                    .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if service.folders.isEmpty {
                    Text(isKo ? "분류 폴더를 만들면 재생 중인 곡이나 하트 곡을 폴더별로 정리해 바로 재생할 수 있습니다." : "Create folders to organize tracks by mood or theme and play any folder anytime.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(service.folders) { folder in
                        let isExpanded = expandedFolderIDs.contains(folder.id)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Button {
                                    if isExpanded {
                                        expandedFolderIDs.remove(folder.id)
                                    } else {
                                        expandedFolderIDs.insert(folder.id)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Image(systemName: "folder.fill")
                                            .foregroundStyle(Color.accentColor)
                                        Text(folder.name)
                                            .font(.callout.weight(.medium))
                                            .lineLimit(1)
                                        Text(isKo ? "\(folder.tracks.count)곡" : "\(folder.tracks.count)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                Button(isKo ? "재생" : "Play") {
                                    service.playFolder(id: folder.id, startingAt: 0, shuffle: false)
                                }
                                .controlSize(.small)
                                .disabled(folder.tracks.isEmpty)

                                Button {
                                    service.playFolder(id: folder.id, startingAt: 0, shuffle: true)
                                } label: {
                                    Image(systemName: "shuffle")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(folder.tracks.isEmpty)

                                Button {
                                    renamingFolder = folder
                                    renameFolderDraft = folder.name
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help(isKo ? "폴더 이름 변경" : "Rename folder")

                                Button {
                                    service.deleteFolder(id: folder.id)
                                    expandedFolderIDs.remove(folder.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                            }

                            if isExpanded {
                                if folder.tracks.isEmpty {
                                    Text(isKo ? "비어 있는 폴더입니다. 재생 중인 곡의 폴더 아이콘을 눌러 추가하세요." : "Folder is empty. Use the folder icon on any track to add songs.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.leading, 22)
                                } else {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach(Array(folder.tracks.enumerated()), id: \.element.id) { tidx, track in
                                            HStack(spacing: 8) {
                                                Button {
                                                    service.playFolder(id: folder.id, startingAt: tidx, shuffle: false)
                                                } label: {
                                                    HStack(spacing: 6) {
                                                        Text("\(tidx + 1)")
                                                            .font(.caption2.monospacedDigit())
                                                            .foregroundStyle(.secondary)
                                                            .frame(width: 18)
                                                        VStack(alignment: .leading, spacing: 1) {
                                                            Text(track.title)
                                                                .font(.caption)
                                                                .lineLimit(1)
                                                            Text(track.artist.isEmpty ? track.channel : track.artist)
                                                                .font(.caption2)
                                                                .foregroundStyle(.secondary)
                                                                .lineLimit(1)
                                                        }
                                                        Spacer()
                                                    }
                                                    .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain)

                                                Button {
                                                    service.removeTrack(trackID: track.id, fromFolder: folder.id)
                                                } label: {
                                                    Image(systemName: "minus.circle")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                                .buttonStyle(.borderless)
                                                .help(isKo ? "폴더에서 빼기" : "Remove from folder")
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        }
                                    }
                                    .padding(.leading, 18)
                                }
                            }
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
            }
        }
    }

    private func createFolderFromField() {
        if let created = service.createFolder(name: newFolderName) {
            expandedFolderIDs.insert(created.id)
            newFolderName = ""
        }
    }

    private func commitQuickNewFolder() {
        if let created = service.createFolder(name: quickNewFolderName) {
            if let track = folderPromptTrack {
                service.addTrack(track, toFolder: created.id)
            }
            expandedFolderIDs.insert(created.id)
        }
        showQuickNewFolderSheet = false
        quickNewFolderName = ""
        folderPromptTrack = nil
    }

    private func commitRenameFolder(_ folder: AIPlaylistFolder) {
        let trimmed = renameFolderDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            service.renameFolder(id: folder.id, newName: trimmed)
        }
        renamingFolder = nil
        renameFolderDraft = ""
    }

    // MARK: - Saved Playlists Card

    private func savedPlaylistsCard(isKo: Bool) -> some View {
        SettingsCard(title: strings.savedSection) {
            if service.savedPlaylists.isEmpty {
                Text(strings.emptySavedHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(service.savedPlaylists) { saved in
                    HStack(spacing: 8) {
                        Image(systemName: "music.note.list")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(saved.title)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Text(isKo
                                 ? "\(saved.tracks.count)곡 · \(saved.engineUsed)"
                                 : "\(saved.tracks.count) tracks · \(saved.engineUsed)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(isKo ? "재생" : "Play") {
                            service.loadSavedPlaylist(saved, autoplay: true)
                        }
                        .controlSize(.small)
                        Button {
                            service.deleteSavedPlaylist(id: saved.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func startGeneration() {
        service.generatePlaylist(
            keyword: keyword,
            engine: engineChoice,
            trackCount: trackCount,
            preferredOllamaModel: ollamaModel
        )
    }

    private func sendPostcard(playImmediately: Bool) {
        let story = postcardStory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !story.isEmpty else { return }
        let nick = postcardNickname
        let song = postcardSong
        postcardStory = ""
        postcardSong = ""
        service.submitListenerLetter(
            nickname: nick,
            story: story,
            requestedSong: song,
            playImmediately: playImmediately,
            engine: engineChoice,
            preferredOllamaModel: ollamaModel
        )
    }

    private func chooseVoiceSample(for slot: AIDJHostSlot) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio, .wav, .mp3, .mpeg4Audio, .aiff]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            voice.importVoiceSample(from: url, for: slot) { _ in }
        }
    }

    private func chooseCustomStyleJSON(for slot: AIDJHostSlot) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            voice.importCustomStyleJSON(from: url, for: slot) { _ in }
        }
    }

    private func chooseStyleExportFolder() {
        let isKo = l10n.language == .ko
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = isKo ? "여기에 폴더 생성" : "Export Here"
        panel.message = isKo
            ? "선택한 위치 안에 새 폴더(MacSuite-Voice-Styles)를 만들어 Supertonic-3 보이스 스타일 JSON 30종을 저장합니다."
            : "Creates a new MacSuite-Voice-Styles folder inside the selected directory with all 30 Supertonic-3 voice style JSON files."
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            let exportDir = AIDJVoiceService.uniqueStyleExportFolderURL(inside: url)
            voice.exportBuiltInStyleJSONs(to: exportDir, privateDirectory: false, allowOverwrite: false, revealInFinder: true)
        }
    }

    private func formatClock(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", locale: Locale(identifier: "en_US_POSIX"), m, s)
    }
}
