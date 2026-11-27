// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

struct AIPlaylistSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = AIPlaylistService.shared

    @AppStorage(DefaultsKey.aiPlaylistPreferredEngine) private var engineRaw = AIPlaylistEngineChoice.auto.rawValue
    @AppStorage(DefaultsKey.aiPlaylistOllamaModel) private var ollamaModel = ""
    @AppStorage(DefaultsKey.aiPlaylistTrackCount) private var trackCount = 15

    @State private var keyword = ""
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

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

                generatorCard(isKo: isKo)

                if service.currentTrack != nil || !service.tracks.isEmpty {
                    nowPlayingCard(isKo: isKo)
                }

                queueCard(isKo: isKo)
                savedPlaylistsCard(isKo: isKo)

                Text(strings.noticeCaption)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .onAppear {
            service.refreshEngineAvailability()
            if keyword.isEmpty && !service.lastKeyword.isEmpty {
                keyword = service.lastKeyword
            }
        }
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

            SettingsRow(symbol: "music.note.list", title: strings.trackCountLabel) {
                Picker("", selection: $trackCount) {
                    Text("10").tag(10)
                    Text("15").tag(15)
                    Text("20").tag(20)
                    Text("30").tag(30)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
            }

            generationStatusBanner(isKo: isKo)
        }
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
        .help(isKo ? "AI 엔진 상태 새로고침" : "Refresh engine availability")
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
                         ? "\(engineLabel) 선곡 완료 · 유튜브 트랙 매칭 중 (\(resolved) / \(total))"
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
                        if let reason = track.reason, !reason.isEmpty {
                            Text(reason)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    HStack(spacing: 6) {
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

    private func startGeneration() {
        service.generatePlaylist(
            keyword: keyword,
            engine: engineChoice,
            trackCount: trackCount,
            preferredOllamaModel: ollamaModel
        )
    }

    private func formatClock(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", locale: Locale(identifier: "en_US_POSIX"), m, s)
    }
}
