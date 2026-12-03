// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Dedicated Settings page for MacAmp Classic MP3 Player (Winamp homage).
struct WinampPlayerSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = WinampPlayerService.shared

    private var strings: WinampPlayerStrings { FeatureStrings.winampPlayer(l10n.language) }
    private var isKo: Bool { l10n.language == .ko }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(strings.pageTitle).font(.title2.bold())
                        Text(strings.hubDescription)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(strings.openMiniWindowButton) {
                        service.openFloatingWindow()
                    }
                    .buttonStyle(.borderedProminent)
                }

                if let err = service.lastError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                SettingsCard(title: strings.playerSection) {
                    WinampClassicDeckView(isFloating: false)

                    Divider()

                    SettingsRow(
                        symbol: "pin",
                        title: strings.alwaysOnTopLabel,
                        caption: isKo
                            ? "분리된 미니 MacAmp 창이 다른 앱 위에도 항상 떠 있도록 고정합니다."
                            : "Keeps the detached mini MacAmp window floating above other apps."
                    ) {
                        Toggle("", isOn: $service.alwaysOnTop)
                            .labelsHidden()
                    }
                }

                SettingsCard(title: strings.equalizerSection) {
                    SettingsRow(
                        symbol: "slider.vertical.3",
                        title: strings.eqEnableLabel
                    ) {
                        Toggle("", isOn: $service.eqEnabled)
                            .labelsHidden()
                    }

                    SettingsRow(
                        symbol: "music.quarternote.3",
                        title: strings.eqPresetLabel
                    ) {
                        Picker("", selection: Binding(
                            get: { service.eqPreset },
                            set: { service.selectEQPreset($0) }
                        )) {
                            ForEach(WinampEQPreset.allCases) { p in
                                Text(p.label(korean: isKo)).tag(p)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 180)
                    }

                    SettingsRow(
                        symbol: "dial.medium",
                        title: strings.eqPreampLabel,
                        caption: String(format: "%+.1f dB", locale: Locale.current, service.eqPreampDB)
                    ) {
                        Slider(value: Binding(
                            get: { Double(service.eqPreampDB) },
                            set: { service.eqPreampDB = Float($0) }
                        ), in: -12...12, step: 0.5)
                        .frame(width: 180)
                    }
                }

                SettingsCard(title: strings.playlistSection) {
                    HStack(spacing: 8) {
                        Button(strings.addFilesButton) { pickAudioFiles() }
                        Button(strings.addFolderButton) { pickAudioFolder() }
                        Button(strings.importM3UButton) { importM3U() }
                        Button(strings.exportM3UButton) { service.exportM3U8ToPanel() }
                            .disabled(service.playlist.isEmpty)
                        Spacer()
                        Button(strings.clearPlaylistButton) { service.clearPlaylist() }
                            .disabled(service.playlist.isEmpty)
                    }
                    .controlSize(.small)

                    Text(isKo
                         ? "MP3, FLAC, M4A, AAC, WAV, AIFF 파일과 전체 음악 폴더, M3U/M3U8 재생목록을 지원합니다. 위 클래식 데크에 바로 드래그해 넣을 수도 있습니다."
                         : "Supports MP3, FLAC, M4A, AAC, WAV, AIFF files, whole music folders, and M3U/M3U8 playlists. Drag and drop directly onto the classic deck above.")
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
        .onAppear { service.setSettingsVisible(true) }
        .onDisappear { service.setSettingsVisible(false) }
    }

    private func pickAudioFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            service.addURLs(panel.urls, autoPlayIfIdle: true)
        }
    }

    private func pickAudioFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            service.addURLs(panel.urls, autoPlayIfIdle: true)
        }
    }

    private func importM3U() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            service.addURLs(panel.urls, autoPlayIfIdle: false)
        }
    }
}
