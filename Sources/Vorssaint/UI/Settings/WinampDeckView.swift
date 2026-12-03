// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Retro classic Winamp-homage ("MacAmp") brushed-steel audio deck with phosphor-green LCD,
/// live 20-bar FFT spectrum analyzer with peak holds, 10-band graphic EQ drawer,
/// Playlist Editor drawer, and Windowshade mode.
struct WinampClassicDeckView: View {
    @ObservedObject private var service = WinampPlayerService.shared
    @ObservedObject private var l10n = L10n.shared

    let isFloating: Bool

    @State private var isDropTargeted: Bool = false
    @State private var playlistSearch: String = ""
    @State private var isSeeking: Bool = false
    @State private var seekDraft: Double = 0

    private var isKo: Bool { l10n.language == .ko }

    // Original retro-metallic MacAmp palette
    private let bezelTop = Color(red: 0.22, green: 0.25, blue: 0.32)
    private let bezelBottom = Color(red: 0.13, green: 0.15, blue: 0.20)
    private let lcdBG = Color(red: 0.04, green: 0.06, blue: 0.08)
    private let phosphorGreen = Color(red: 0.18, green: 0.96, blue: 0.42)
    private let phosphorAmber = Color(red: 0.98, green: 0.78, blue: 0.18)

    private var filteredPlaylist: [(offset: Int, item: WinampTrackItem)] {
        let indexed = service.playlist.enumerated().map { (offset: $0.offset, item: $0.element) }
        let q = playlistSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return indexed }
        return indexed.filter {
            $0.item.displayTitle.lowercased().contains(q)
                || $0.item.album.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar

            if !(isFloating && service.isWindowshade) {
                mainDeckBody
                if service.showEQDrawer {
                    eqDrawerBody
                }
                if service.showPlaylistDrawer {
                    playlistDrawerBody
                }
            }
        }
        .background(
            LinearGradient(colors: [bezelTop, bezelBottom], startPoint: .top, endPoint: .bottom)
        )
        .overlay(
            RoundedRectangle(cornerRadius: isFloating ? 8 : 10, style: .continuous)
                .stroke(isDropTargeted ? phosphorGreen : Color.white.opacity(0.14), lineWidth: isDropTargeted ? 2 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: isFloating ? 8 : 10, style: .continuous))
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    // MARK: - Titlebar (Classic Brushed Steel + Windowshade)

    private var titleBar: some View {
        HStack(spacing: 6) {
            // Retro glowing status jewel
            Circle()
                .fill(service.isPlaying ? phosphorGreen : (service.isPaused ? phosphorAmber : Color.gray.opacity(0.5)))
                .frame(width: 7, height: 7)
                .shadow(color: service.isPlaying ? phosphorGreen.opacity(0.8) : .clear, radius: 3)

            Text("MACAMP")
                .font(.system(size: 10.5, weight: .black, design: .monospaced))
                .tracking(1.6)
                .foregroundStyle(Color(red: 0.85, green: 0.90, blue: 0.98))

            // Brushed metallic titlebar groove lines
            VStack(spacing: 2) {
                Rectangle().fill(Color.white.opacity(0.18)).frame(height: 1)
                Rectangle().fill(Color.black.opacity(0.45)).frame(height: 1)
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
            }
            .frame(maxWidth: .infinity)

            if isFloating && service.isWindowshade {
                Text(WinampPlayerSupport.formatClock(service.currentTime))
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(phosphorGreen)
                miniTitleButton(service.isPlaying ? "pause.fill" : "play.fill") {
                    service.togglePlayPause()
                }
                miniTitleButton("forward.end.fill") {
                    service.nextTrack(manualSkip: true)
                }
            }

            if isFloating {
                miniTitleButton(service.isWindowshade ? "rectangle.expand.vertical" : "minus") {
                    service.isWindowshade.toggle()
                }
                .help(isKo ? "윈도우셰이드 접기/펼치기" : "Toggle Windowshade")

                miniTitleButton("xmark") {
                    service.closeFloatingWindow()
                }
                .help(isKo ? "창 닫기" : "Close Window")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(
            LinearGradient(
                colors: [Color(red: 0.17, green: 0.21, blue: 0.30), Color(red: 0.11, green: 0.13, blue: 0.19)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - Main Classic Deck Body

    private var mainDeckBody: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                // Left LCD: Clock + Live 20-bar FFT Spectrum Analyzer
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: service.isPlaying ? "play.fill" : (service.isPaused ? "pause.fill" : "stop.fill"))
                            .font(.system(size: 9))
                            .foregroundStyle(service.isPlaying ? phosphorGreen : phosphorAmber)

                        let clockSeconds = service.showRemainingTime
                            ? max(0, service.duration - service.currentTime)
                            : service.currentTime
                        Text(WinampPlayerSupport.formatClock(clockSeconds, remaining: service.showRemainingTime))
                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                            .foregroundStyle(phosphorGreen)
                            .shadow(color: phosphorGreen.opacity(0.45), radius: 4)
                            .onTapGesture {
                                service.showRemainingTime.toggle()
                            }
                            .help(isKo ? "클릭하여 경과/남은 시간 전환" : "Click to toggle elapsed/remaining")
                    }

                    spectrumCanvas
                        .frame(height: 30)
                }
                .padding(7)
                .frame(width: 126)
                .background(lcdBG, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black.opacity(0.8), lineWidth: 1))

                // Right LCD: Scrolling Track Marquee + kbps/kHz/STEREO + Volume/Balance
                VStack(alignment: .leading, spacing: 5) {
                    // Track ticker display
                    HStack {
                        Text(WinampPlayerSupport.marqueeText(
                            track: service.currentTrack,
                            index: service.currentIndex,
                            total: service.playlist.count
                        ))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(phosphorGreen)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(lcdBG, in: RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.8), lineWidth: 1))

                    // Bitrate / Sample Rate / Stereo LEDs
                    HStack(spacing: 5) {
                        let kbps = service.currentTrack?.bitrateKbps ?? 0
                        let khz = (service.currentTrack?.sampleRateHz ?? 44_100) / 1000
                        let isStereo = (service.currentTrack?.channelCount ?? 2) >= 2
                        lcdBadge(kbps > 0 ? "\(kbps)" : "---", suffix: "kbps")
                        lcdBadge("\(khz)", suffix: "kHz")
                        Spacer(minLength: 2)
                        Text(isStereo ? "STEREO" : "MONO")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(service.isPlaying ? phosphorGreen : Color.gray.opacity(0.55))
                    }

                    // Volume + Balance sliders
                    HStack(spacing: 6) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Color(white: 0.72))
                        Slider(value: Binding(
                            get: { Double(service.volume) },
                            set: { service.volume = Float($0) }
                        ), in: 0...1)
                        .controlSize(.mini)
                        .tint(phosphorGreen)

                        Text("L/R")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color(white: 0.65))
                        Slider(value: Binding(
                            get: { Double(service.balance) },
                            set: { service.balance = Float($0) }
                        ), in: -1...1)
                        .controlSize(.mini)
                        .frame(width: 52)
                        .tint(phosphorAmber)
                    }
                }
            }

            // Seek Slider
            Slider(
                value: Binding(
                    get: { isSeeking ? seekDraft : service.currentTime },
                    set: { seekDraft = $0 }
                ),
                in: 0...max(1, service.duration),
                onEditingChanged: { editing in
                    isSeeking = editing
                    if !editing {
                        service.seek(to: seekDraft)
                    }
                }
            )
            .controlSize(.mini)
            .tint(phosphorAmber)
            .disabled(service.currentTrack == nil)

            // Classic Transport Row + SHUF / REP / EQ / PL LEDs
            HStack(spacing: 4) {
                transportButton("backward.end.fill") { service.previousTrack() }
                transportButton("play.fill", active: service.isPlaying) { service.play() }
                transportButton("pause.fill", active: service.isPaused) { service.pause() }
                transportButton("stop.fill") { service.stop() }
                transportButton("forward.end.fill") { service.nextTrack(manualSkip: true) }
                transportButton("eject.fill") { openFilesPanel() }
                    .help(isKo ? "MP3/오디오 파일 열기" : "Open Audio Files")

                Spacer(minLength: 4)

                ledToggle("SHUF", active: service.shuffle) {
                    service.shuffle.toggle()
                }
                ledToggle(service.repeatMode == .one ? "REP1" : "REP", active: service.repeatMode != .off) {
                    service.repeatMode = service.repeatMode.next
                }
                ledToggle("EQ", active: service.showEQDrawer) {
                    service.showEQDrawer.toggle()
                }
                ledToggle("PL", active: service.showPlaylistDrawer) {
                    service.showPlaylistDrawer.toggle()
                }
            }
        }
        .padding(9)
    }

    // MARK: - Live 20-Band Spectrum Canvas

    private var spectrumCanvas: some View {
        GeometryReader { geo in
            let bars = service.spectrumBars
            let peaks = service.spectrumPeaks
            let count = max(1, bars.count)
            let gap: CGFloat = 1.5
            let barW = max(2, (geo.size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            let h = geo.size.height

            Canvas { ctx, size in
                for i in 0..<count {
                    let x = CGFloat(i) * (barW + gap)
                    let level = CGFloat(max(0, min(1, bars[i])))
                    let barH = max(1.5, level * h)
                    let rect = CGRect(x: x, y: h - barH, width: barW, height: barH)
                    let grad = Gradient(colors: [
                        Color(red: 0.96, green: 0.22, blue: 0.20),
                        Color(red: 0.98, green: 0.85, blue: 0.16),
                        Color(red: 0.16, green: 0.92, blue: 0.36),
                    ])
                    ctx.fill(
                        Path(rect),
                        with: .linearGradient(grad, startPoint: CGPoint(x: x, y: 0), endPoint: CGPoint(x: x, y: h))
                    )
                    // Floating peak-hold dot
                    let peak = CGFloat(max(0, min(1, peaks[i])))
                    if peak > 0.04 {
                        let py = max(0, h - peak * h - 1.5)
                        ctx.fill(
                            Path(CGRect(x: x, y: py, width: barW, height: 1.8)),
                            with: .color(Color.white.opacity(0.92))
                        )
                    }
                }
            }
        }
    }

    // MARK: - 10-Band Graphic Equalizer Drawer

    private var eqDrawerBody: some View {
        VStack(spacing: 6) {
            Rectangle().fill(Color.black.opacity(0.6)).frame(height: 1)
            HStack(spacing: 6) {
                ledToggle("ON", active: service.eqEnabled) {
                    service.eqEnabled.toggle()
                }
                Text("10-BAND GRAPHIC EQ")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(white: 0.72))
                Spacer()
                Picker("", selection: Binding(
                    get: { service.eqPreset },
                    set: { service.selectEQPreset($0) }
                )) {
                    ForEach(WinampEQPreset.allCases) { p in
                        Text(p.label(korean: isKo)).tag(p)
                    }
                }
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 118)
            }

            HStack(alignment: .bottom, spacing: 4) {
                // Preamp column
                eqBandColumn(
                    label: "PRE",
                    value: Binding(
                        get: { Double(service.eqPreampDB) },
                        set: { service.eqPreampDB = Float($0) }
                    ),
                    accent: phosphorAmber
                )
                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1, height: 74)
                    .padding(.horizontal, 2)

                ForEach(0..<WinampEQPreset.bandLabels.count, id: \.self) { idx in
                    eqBandColumn(
                        label: WinampEQPreset.bandLabels[idx],
                        value: Binding(
                            get: { Double(idx < service.eqBandGains.count ? service.eqBandGains[idx] : 0) },
                            set: { service.setEQBand(index: idx, gainDB: Float($0)) }
                        ),
                        accent: phosphorGreen
                    )
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .background(lcdBG.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
        }
        .padding(.horizontal, 9)
        .padding(.bottom, 8)
    }

    private func eqBandColumn(label: String, value: Binding<Double>, accent: Color) -> some View {
        let normalized = (value.wrappedValue + 12.0) / 24.0
        return VStack(spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 6)
                        .frame(maxWidth: .infinity)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(service.eqEnabled ? accent : Color.gray.opacity(0.4))
                        .frame(width: 6, height: max(2, geo.size.height * CGFloat(normalized)))
                        .frame(maxWidth: .infinity)
                    // Thumb cap
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color(white: 0.88))
                        .frame(width: 14, height: 5)
                        .offset(y: -max(0, min(geo.size.height - 5, geo.size.height * CGFloat(normalized) - 2.5)))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            let ratio = 1.0 - max(0, min(1, Double(g.location.y / max(1, geo.size.height))))
                            value.wrappedValue = (ratio * 24.0) - 12.0
                        }
                )
            }
            .frame(height: 62)

            Text(label)
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color(white: 0.68))
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Playlist Editor Drawer

    private var playlistDrawerBody: some View {
        VStack(spacing: 5) {
            Rectangle().fill(Color.black.opacity(0.6)).frame(height: 1)
            HStack(spacing: 6) {
                Text("PLAYLIST (\(service.playlist.count))")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(white: 0.72))
                TextField(isKo ? "검색…" : "Filter…", text: $playlistSearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(phosphorGreen)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(lcdBG, in: RoundedRectangle(cornerRadius: 3))
                miniTitleButton("plus") { openFilesPanel() }
                    .help(isKo ? "음원 추가" : "Add Audio")
                miniTitleButton("folder.badge.plus") { openFolderPanel() }
                    .help(isKo ? "폴더 추가" : "Add Folder")
                miniTitleButton("trash") { service.clearPlaylist() }
                    .help(isKo ? "목록 비우기" : "Clear Playlist")
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if filteredPlaylist.isEmpty {
                        Text(isKo ? "MP3 · FLAC · M4A 파일이나 폴더를 여기에 끌어다 놓으세요" : "Drop MP3 / FLAC / M4A files or folders here")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(phosphorGreen.opacity(0.55))
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 28)
                    } else {
                        ForEach(filteredPlaylist, id: \.item.id) { entry in
                            let isCurrent = service.currentIndex == entry.offset
                            HStack(spacing: 6) {
                                Text("\(entry.offset + 1).")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(isCurrent ? Color.white : phosphorGreen.opacity(0.7))
                                    .frame(width: 24, alignment: .trailing)
                                Text(entry.item.displayTitle)
                                    .font(.system(size: 11, weight: isCurrent ? .bold : .regular, design: .monospaced))
                                    .foregroundStyle(isCurrent ? Color.white : phosphorGreen)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 4)
                                Text(WinampPlayerSupport.formatClock(entry.item.duration))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(isCurrent ? Color.white.opacity(0.9) : phosphorGreen.opacity(0.7))
                                Button {
                                    service.removeTrack(id: entry.item.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(Color(white: 0.6))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                isCurrent ? Color(red: 0.08, green: 0.25, blue: 0.56) : Color.clear
                            )
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                service.play(index: entry.offset)
                            }
                            .onTapGesture(count: 1) {
                                if !isCurrent && !service.isPlaying {
                                    service.play(index: entry.offset)
                                }
                            }
                        }
                    }
                }
                .padding(4)
            }
            .frame(height: isFloating ? 156 : 190)
            .background(lcdBG, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black.opacity(0.85), lineWidth: 1))
        }
        .padding(.horizontal, 9)
        .padding(.bottom, 9)
    }

    // MARK: - Retro Control Atoms

    private func lcdBadge(_ value: String, suffix: String) -> some View {
        HStack(spacing: 2) {
            Text(value)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(phosphorGreen)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(lcdBG, in: RoundedRectangle(cornerRadius: 2))
            Text(suffix)
                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color(white: 0.72))
        }
    }

    private func transportButton(_ symbol: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(active ? phosphorGreen : Color(white: 0.88))
                .frame(width: 26, height: 22)
                .background(
                    LinearGradient(
                        colors: active
                            ? [Color(red: 0.14, green: 0.24, blue: 0.19), Color(red: 0.10, green: 0.17, blue: 0.14)]
                            : [Color(red: 0.34, green: 0.38, blue: 0.46), Color(red: 0.20, green: 0.23, blue: 0.30)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    in: RoundedRectangle(cornerRadius: 3)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(active ? phosphorGreen.opacity(0.7) : Color.white.opacity(0.20), lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
    }

    private func ledToggle(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Circle()
                    .fill(active ? phosphorGreen : Color.black.opacity(0.55))
                    .frame(width: 4.5, height: 4.5)
                    .shadow(color: active ? phosphorGreen : .clear, radius: 2)
                Text(label)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(active ? Color.white : Color(white: 0.68))
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .background(Color(red: 0.18, green: 0.21, blue: 0.28), in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.16), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private func miniTitleButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color(white: 0.84))
                .frame(width: 18, height: 16)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain)
    }

    private func openFilesPanel() {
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

    private func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            service.addURLs(panel.urls, autoPlayIfIdle: true)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var collected: [URL] = []
        let group = DispatchGroup()
        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    DispatchQueue.main.async { collected.append(url) }
                } else if let url = item as? URL {
                    DispatchQueue.main.async { collected.append(url) }
                }
            }
        }
        group.notify(queue: .main) {
            if !collected.isEmpty {
                service.addURLs(collected, autoPlayIfIdle: true)
            }
        }
        return true
    }
}
