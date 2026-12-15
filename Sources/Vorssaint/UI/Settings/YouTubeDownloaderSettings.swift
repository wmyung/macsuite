// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

struct YouTubeDownloaderSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = YouTubeDownloaderService.shared

    @AppStorage(DefaultsKey.youtubeDownloadMode) private var modeRaw = YouTubeDownloadMode.video.rawValue
    @AppStorage(DefaultsKey.youtubeVideoQuality) private var qualityRaw = YouTubeVideoQuality.p1080.rawValue
    @AppStorage(DefaultsKey.youtubeAudioFormat) private var audioFormatRaw = YouTubeAudioFormat.m4a.rawValue
    @AppStorage(DefaultsKey.youtubeAllowPlaylist) private var allowPlaylist = false

    @State private var urlText = ""

    private var strings: YouTubeDownloaderStrings { FeatureStrings.youtubeDownloader(l10n.language) }
    private var mode: YouTubeDownloadMode { YouTubeDownloadMode(rawValue: modeRaw) ?? .video }
    private var videoQuality: YouTubeVideoQuality { YouTubeVideoQuality(rawValue: qualityRaw) ?? .p1080 }
    private var audioFormat: YouTubeAudioFormat { YouTubeAudioFormat(rawValue: audioFormatRaw) ?? .m4a }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(strings.hubDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                downloadCard
                engineCard
                recentCard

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
            service.refreshBinaries()
            if let prefill = service.pendingPrefillURL, !prefill.isEmpty {
                urlText = prefill
                service.pendingPrefillURL = nil
            } else if urlText.isEmpty, let clip = service.clipboardYouTubeURL() {
                urlText = clip.absoluteString
            }
        }
        .onChange(of: service.pendingPrefillURL) { _, newValue in
            if let prefill = newValue, !prefill.isEmpty {
                urlText = prefill
                service.pendingPrefillURL = nil
            }
        }
    }

    private var downloadCard: some View {
        SettingsCard(title: strings.urlSection) {
            HStack(spacing: 8) {
                TextField(strings.urlPlaceholder, text: $urlText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))
                    .onSubmit { triggerDownload() }

                Button(strings.pasteButton) {
                    if let clip = NSPasteboard.general.string(forType: .string) {
                        urlText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }

            if let parsed = YouTubeDownloaderSupport.validatedURL(from: urlText) {
                let isKo = l10n.language == .ko
                if YouTubeDownloaderSupport.isPlaylistURL(parsed) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "list.bullet.rectangle.portrait.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(isKo
                             ? "재생목록 링크가 감지되었습니다. 포함된 모든 동영상을 번호순 하위 폴더로 내려받습니다."
                             : "Playlist link detected. Every video in the playlist will be downloaded into a numbered subfolder.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if YouTubeDownloaderSupport.hasPlaylistParameter(parsed) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(allowPlaylist ? Color.accentColor : Color.secondary)
                        Text(allowPlaylist
                             ? (isKo ? "재생목록 전체 다운로드가 켜져 있습니다. 이 목록의 모든 영상을 내려받습니다." : "Full playlist download is ON; all videos in this list will download.")
                             : (isKo ? "재생목록이 포함된 영상 링크입니다. 전체 목록을 받으려면 아래 '재생목록 전체 다운로드'를 켜세요." : "This watch link includes a playlist. Turn on 'Download full playlist' below to save every video."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Divider()

            SettingsRow(symbol: "film", title: strings.modeLabel) {
                Picker("", selection: $modeRaw) {
                    Text(strings.modeVideo).tag(YouTubeDownloadMode.video.rawValue)
                    Text(strings.modeAudio).tag(YouTubeDownloadMode.audio.rawValue)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 230)
            }

            if mode == .video {
                SettingsRow(symbol: "sparkles.tv", title: strings.qualityLabel) {
                    Picker("", selection: $qualityRaw) {
                        ForEach(YouTubeVideoQuality.allCases) { q in
                            Text(q.displayLabel).tag(q.rawValue)
                        }
                    }
                    .labelsHidden()
                    .frame(minWidth: 150, maxWidth: 210)
                }
            } else {
                SettingsRow(symbol: "waveform", title: strings.audioFormatLabel) {
                    Picker("", selection: $audioFormatRaw) {
                        ForEach(YouTubeAudioFormat.allCases) { fmt in
                            Text(fmt.displayLabel).tag(fmt.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }
            }

            SettingsRow(symbol: "list.bullet.rectangle", title: strings.playlistToggle,
                        caption: strings.playlistCaption) {
                Toggle(strings.playlistToggle, isOn: $allowPlaylist)
                    .labelsHidden()
            }

            Divider()

            SettingsRow(symbol: "folder", title: strings.saveFolderLabel,
                        caption: (service.saveDirectory as NSString).abbreviatingWithTildeInPath) {
                HStack(spacing: 6) {
                    Button(strings.openFolderButton) {
                        service.openSaveFolder()
                    }
                    Button(strings.chooseFolderButton) {
                        chooseFolder()
                    }
                }
            }

            statusView

            HStack {
                Spacer()
                if service.state.isBusy {
                    Button(strings.cancelButton) {
                        service.cancel()
                    }
                }
                Button(strings.downloadButton) {
                    triggerDownload()
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.state.isBusy || YouTubeDownloaderSupport.validatedURL(from: urlText) == nil)
            }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch service.state {
        case .idle:
            EmptyView()
        case let .installingEngine(message):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .padding(8)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case let .downloading(title, progress, detail, playlistIndex, playlistCount, phase):
            let isKo = l10n.language == .ko
            let phaseText: String = {
                switch phase {
                case "postprocess": return isKo ? "병합·변환 중" : "Merging / Converting"
                case "prepare": return isKo ? "준비 중" : "Preparing"
                default: return isKo ? "다운로드 중" : "Downloading"
                }
            }()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(phaseText)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                    if let title, !title.isEmpty {
                        Text(title)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                    }
                    Spacer()
                    if let idx = playlistIndex, let cnt = playlistCount, cnt > 1 {
                        Text("\(idx) / \(cnt)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }

                if let idx = playlistIndex, let cnt = playlistCount, cnt > 1 {
                    let completed = Double(max(0, idx - 1)) + (progress ?? 0)
                    let overall = min(max(completed / Double(cnt), 0), 1)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(isKo ? "전체 재생목록 진행률" : "Overall playlist progress")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int((overall * 100).rounded()))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: overall)
                            .progressViewStyle(.linear)
                    }
                }

                if let progress {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(isKo ? "현재 파일" : "Current item")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                        }
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                    }
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }

                Text(detail)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case let .finished(title, filePath, fileCount, skippedCount):
            let isKo = l10n.language == .ko
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption.weight(.medium)).lineLimit(1)
                    if fileCount > 1 || skippedCount > 0 {
                        Text(isKo
                             ? "저장 완료 \(fileCount)개" + (skippedCount > 0 ? " (비공개·삭제 등 \(skippedCount)개 건너뜀)" : "")
                             : "Saved \(fileCount) file(s)" + (skippedCount > 0 ? " (\(skippedCount) skipped)" : ""))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(strings.revealButton) {
                    service.revealInFinder(path: filePath)
                }
                .controlSize(.small)
            }
            .padding(8)
            .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case let .failed(reason):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .padding(8)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var engineCard: some View {
        SettingsCard(title: strings.engineSection) {
            SettingsRow(
                symbol: "arrow.down.circle",
                title: strings.ytdlpLabel,
                caption: service.ytdlpPath.map { "\($0) \(service.ytdlpVersion.map { "(\($0))" } ?? "")" }
                    ?? (l10n.language == .ko ? "미설치 (버튼을 누르면 공식 yt-dlp 바이너리를 자동 설치합니다)" : "Not installed (click to install official yt-dlp binary)")
            ) {
                Button(service.ytdlpPath == nil ? strings.installEngineButton : strings.updateEngineButton) {
                    service.installOrUpdateEngine()
                }
                .disabled(service.state.isBusy)
            }

            SettingsRow(
                symbol: "waveform.and.magnifyingglass",
                title: strings.ffmpegLabel,
                caption: service.ffmpegPath
                    ?? (l10n.language == .ko ? "선택 사항 (M4A·단일 MP4는 없이도 가능 · MP3/4K 병합은 brew install ffmpeg)" : "Optional (M4A & single MP4 work without it; brew install ffmpeg for MP3/4K merge)")
            ) {
                Image(systemName: service.ffmpegPath != nil ? "checkmark.circle.fill" : "minus.circle")
                    .foregroundStyle(service.ffmpegPath != nil ? .green : .secondary)
            }
        }
    }

    private var recentCard: some View {
        SettingsCard(title: strings.recentSection) {
            if service.recentDownloads.isEmpty {
                Text(strings.emptyRecent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(service.recentDownloads) { item in
                    HStack(spacing: 8) {
                        Image(systemName: item.mode == .video ? "film" : "waveform")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.callout.weight(.medium)).lineLimit(1)
                            Text((item.filePath as NSString).lastPathComponent)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button(strings.revealButton) {
                            service.revealInFinder(path: item.filePath)
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private func triggerDownload() {
        service.startDownload(
            rawURL: urlText,
            mode: mode,
            videoQuality: videoQuality,
            audioFormat: audioFormat,
            allowPlaylist: allowPlaylist
        )
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: service.saveDirectory)
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            service.saveDirectory = url.path
        }
    }
}
