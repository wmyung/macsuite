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

                Text(strings.noticeCaption)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.switch)
        .onAppear {
            service.refreshBinaries()
            if urlText.isEmpty, let clip = service.clipboardYouTubeURL() {
                urlText = clip.absoluteString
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

            Divider()

            SettingsRow(symbol: "film", title: strings.modeLabel) {
                Picker("", selection: $modeRaw) {
                    Text(strings.modeVideo).tag(YouTubeDownloadMode.video.rawValue)
                    Text(strings.modeAudio).tag(YouTubeDownloadMode.audio.rawValue)
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
            }

            if mode == .video {
                SettingsRow(symbol: "sparkles.tv", title: strings.qualityLabel) {
                    Picker("", selection: $qualityRaw) {
                        ForEach(YouTubeVideoQuality.allCases) { q in
                            Text(q.displayLabel).tag(q.rawValue)
                        }
                    }
                    .frame(width: 140)
                }
            } else {
                SettingsRow(symbol: "waveform", title: strings.audioFormatLabel) {
                    Picker("", selection: $audioFormatRaw) {
                        ForEach(YouTubeAudioFormat.allCases) { fmt in
                            Text(fmt.displayLabel).tag(fmt.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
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
                Text(message).font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(8)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case let .downloading(title, progress, detail):
            VStack(alignment: .leading, spacing: 6) {
                if let title, !title.isEmpty {
                    Text(title).font(.caption.weight(.medium)).lineLimit(1)
                }
                if let progress {
                    ProgressView(value: progress)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(detail)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(8)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case let .finished(title, filePath):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(title).font(.caption.weight(.medium)).lineLimit(1)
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
