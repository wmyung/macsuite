// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

/// Compact unified quick-control strip embedded directly inside MacSuite's Menu Panel.
/// Keeps TailIME, Bluetooth Earphone Quick Connect, Display HiDPI/Hz, and Tailscale
/// natively accessible from MacSuite's single menu bar icon (no separate app needed).
struct MacSuiteQuickStrip: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var tailIME = TailIMEService.shared
    @ObservedObject private var btAudio = BluetoothAudioService.shared
    @ObservedObject private var displayMode = DisplayModeService.shared
    @ObservedObject private var virtualDisplay = VirtualDisplayService.shared
    @ObservedObject private var tailscaleDisplay = TailscaleDisplayService.shared
    @ObservedObject private var tailscale = TailscaleQuickService.shared
    @ObservedObject private var tailscaleShare = TailscaleFileShareService.shared
    @ObservedObject private var menuBarOrganizer = MenuBarOrganizerService.shared
    @ObservedObject private var youtube = YouTubeDownloaderService.shared
    @ObservedObject private var pdfTools = PDFFileToolsService.shared
    @ObservedObject private var worldRadio = WorldRadioService.shared
    @ObservedObject private var aiPlaylist = AIPlaylistService.shared
    @ObservedObject private var winamp = WinampPlayerService.shared
    @ObservedObject private var cloudDrive = CloudDriveMountService.shared
    @ObservedObject private var skyObservatory = SkyObservatoryService.shared

    private var hasAnyItem: Bool {
        AppFeature.tailIME.isAvailable
            || AppFeature.bluetoothAudio.isAvailable
            || AppFeature.displayMode.isAvailable
            || AppFeature.tailscaleQuick.isAvailable
            || AppFeature.tailscaleFileShare.isAvailable
            || AppFeature.cloudDriveMount.isAvailable
            || AppFeature.qrCodeGenerator.isAvailable
            || AppFeature.menuBarOrganizer.isAvailable
            || AppFeature.youtubeDownloader.isAvailable
            || AppFeature.pdfFileTools.isAvailable
            || AppFeature.aiTokenBar.isAvailable
            || AppFeature.worldRadio.isAvailable
            || AppFeature.aiPlaylistDJ.isAvailable
            || AppFeature.winampPlayer.isAvailable
            || AppFeature.skyObservatory.isAvailable
    }

    var body: some View {
        if hasAnyItem {
            VStack(alignment: .leading, spacing: 6) {
                if let pending = displayMode.pendingRevert {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.badge.exclamationmark")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                        Text("\(pending.displayName) (\(pending.secondsRemaining)s)")
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Button(l10n.language == .ko ? "복구" : "Revert") {
                            displayMode.revertPendingModeNow()
                        }
                        .controlSize(.mini)
                        Button(l10n.language == .ko ? "유지" : "Keep") {
                            displayMode.keepPendingMode()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if AppFeature.tailIME.isAvailable && tailIME.keychainErrorStatus != nil && !tailIME.standaloneTailIMEConflict {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                            Text(l10n.language == .ko
                                 ? "TailIME 원격 키 잠김 — 1회 복구 필요"
                                 : "TailIME remote key locked — recovery needed")
                                .font(.system(size: 10, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 6) {
                            Button(l10n.language == .ko ? "키체인 1회 허용" : "Unlock Keychain") {
                                tailIME.retryKeychainUnlock()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(tailIME.keychainLoading)
                            Button(l10n.language == .ko ? "새 로컬 키 복구" : "New Local Key") {
                                tailIME.resetToLocalIdentityKey()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(tailIME.keychainLoading)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if AppFeature.tailIME.isAvailable && tailIME.legacyIdentityMismatch && !tailIME.standaloneTailIMEConflict {
                    HStack(spacing: 6) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                        Text(l10n.language == .ko ? "기존 TailIME 키 가져오기 필요" : "Import legacy TailIME key")
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Button(l10n.language == .ko ? "가져오기" : "Import") {
                            tailIME.importLegacyTailIMEIdentity()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .disabled(tailIME.keychainLoading)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                HStack(spacing: 6) {
                    if AppFeature.tailIME.isAvailable {
                        tailIMEChip
                    }
                    if AppFeature.bluetoothAudio.isAvailable {
                        bluetoothChip
                    }
                }

                if AppFeature.displayMode.isAvailable || AppFeature.tailscaleQuick.isAvailable {
                    HStack(spacing: 6) {
                        if AppFeature.displayMode.isAvailable {
                            displayChip
                        }
                        if AppFeature.tailscaleQuick.isAvailable {
                            tailscaleChip
                        }
                    }
                }

                if AppFeature.menuBarOrganizer.isAvailable || AppFeature.youtubeDownloader.isAvailable {
                    HStack(spacing: 6) {
                        if AppFeature.menuBarOrganizer.isAvailable {
                            menuBarOrganizerChip
                        }
                        if AppFeature.youtubeDownloader.isAvailable {
                            youtubeChip
                        }
                    }
                }
                if AppFeature.pdfFileTools.isAvailable || AppFeature.worldRadio.isAvailable {
                    HStack(spacing: 6) {
                        if AppFeature.pdfFileTools.isAvailable {
                            pdfToolsChip
                        }
                        if AppFeature.worldRadio.isAvailable {
                            worldRadioChip
                        }
                    }
                }
                if AppFeature.aiPlaylistDJ.isAvailable || AppFeature.qrCodeGenerator.isAvailable {
                    HStack(spacing: 6) {
                        if AppFeature.aiPlaylistDJ.isAvailable {
                            aiPlaylistChip
                        }
                        if AppFeature.qrCodeGenerator.isAvailable {
                            qrCodeChip
                        }
                    }
                }
                if AppFeature.winampPlayer.isAvailable || AppFeature.cloudDriveMount.isAvailable {
                    HStack(spacing: 6) {
                        if AppFeature.winampPlayer.isAvailable {
                            winampChip
                        }
                        if AppFeature.cloudDriveMount.isAvailable {
                            cloudDriveChip
                        }
                    }
                }
                if AppFeature.aiTokenBar.isAvailable || AppFeature.skyObservatory.isAvailable {
                    HStack(spacing: 6) {
                        if AppFeature.aiTokenBar.isAvailable {
                            aiTokenBarChip
                        }
                        if AppFeature.skyObservatory.isAvailable {
                            skyObservatoryChip
                        }
                    }
                }
            }
        }
    }

    private var tailIMEChip: some View {
        let isKo = l10n.language == .ko
        return HStack(spacing: 6) {
            Button {
                if tailIME.standaloneTailIMEConflict {
                    tailIME.adoptFromStandaloneTailIME()
                } else {
                    tailIME.toggleLocalLanguage()
                }
            } label: {
                HStack(spacing: 5) {
                    Text(tailIME.standaloneTailIMEConflict ? "!" : tailIME.currentLanguage.shortBadge)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(tailIME.standaloneTailIMEConflict
                                      ? Color.orange
                                      : (tailIME.currentLanguage == .korean ? Color.accentColor : Color.secondary))
                        )
                    VStack(alignment: .leading, spacing: 0) {
                        Text("TailIME")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(tailIME.standaloneTailIMEConflict
                             ? (isKo ? "클릭해 내장 전환" : "Switch built-in")
                             : (tailIME.isPaused ? (isKo ? "일시정지" : "Paused") : tailIME.currentLanguage.displayName))
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.tailIME))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var bluetoothChip: some View {
        let isKo = l10n.language == .ko
        let topDev = btAudio.devices.first
        return HStack(spacing: 6) {
            Button {
                if let topDev {
                    btAudio.toggleConnection(for: topDev)
                } else {
                    appDelegate()?.openSettings(to: FeatureSettingsDestination(.bluetoothAudio))
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: topDev?.kind.sfSymbolName ?? "airpodspro")
                        .font(.system(size: 12))
                        .foregroundStyle(topDev?.isConnected == true ? Color.accentColor : .secondary)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(topDev?.name ?? (isKo ? "BT 이어폰" : "BT Audio"))
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(topDev == nil
                             ? (isKo ? "페어링 기기 없음" : "No device")
                             : (topDev!.isConnected
                                ? (btAudio.micLockEnabled ? (isKo ? "연결 · 마이크 고정" : "Connected · Mic Lock") : (isKo ? "연결됨" : "Connected"))
                                : (isKo ? "클릭해 연결" : "Tap to connect")))
                            .font(.system(size: 9))
                            .foregroundStyle(topDev?.isConnected == true ? .green : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.bluetoothAudio))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var displayChip: some View {
        let isKo = l10n.language == .ko
        let top = displayMode.displays.first
        let titleText: String = {
            if virtualDisplay.isActive {
                return isKo ? "가상 화면" : "Virtual Display"
            }
            return top?.name ?? "Display"
        }()
        return HStack(spacing: 6) {
            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.displayMode))
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: virtualDisplay.isActive ? "rectangle.dashed.badge.record" : "sparkles.tv")
                        .font(.system(size: 11))
                        .foregroundStyle(virtualDisplay.isActive ? Color.green : Color.accentColor)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(titleText)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(top?.currentMode?.shortSummary ?? "HiDPI / Hz")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            if virtualDisplay.isSupported {
                Menu {
                    Section(isKo ? "가상 화면 빠른 해상도 전환" : "Quick Virtual Display Presets") {
                        ForEach(VirtualDisplayPresetCatalog.quickMenuPresets) { preset in
                            let suffix = preset.defaultHiDPI ? "HiDPI" : "1x"
                            Button("\(preset.resolutionLabel) (\(suffix)) · \(preset.subtitle(korean: isKo))") {
                                virtualDisplay.quickSelectPreset(preset)
                            }
                        }
                    }
                    Divider()
                    Section(isKo ? "가상 디스플레이 모드" : "Virtual Display Mode") {
                        ForEach(VirtualDisplayActivationMode.allCases) { mode in
                            Button {
                                virtualDisplay.setActivationMode(mode)
                            } label: {
                                if virtualDisplay.activationMode == mode {
                                    Label(mode.label(korean: isKo), systemImage: "checkmark")
                                } else {
                                    Text(mode.label(korean: isKo))
                                }
                            }
                        }
                    }
                    Divider()
                    Section(isKo ? "Tailscale 보조 모니터" : "Tailscale Secondary Monitor") {
                        if tailscaleDisplay.isRunning {
                            Button(isKo
                                   ? "보조 모니터 중지 (\(tailscaleDisplay.activeWidth)×\(tailscaleDisplay.activeHeight))"
                                   : "Stop Secondary Monitor (\(tailscaleDisplay.activeWidth)×\(tailscaleDisplay.activeHeight))") {
                                tailscaleDisplay.stop()
                            }
                            Button(isKo ? "연결 주소 복사" : "Copy Connection URL") {
                                tailscaleDisplay.copyConnectionURL()
                            }
                        } else {
                            Button(isKo ? "보조 모니터 시작 (QR · 브라우저)" : "Start Secondary Monitor (QR / Browser)") {
                                tailscaleDisplay.start()
                                appDelegate()?.openSettings(to: FeatureSettingsDestination(.displayMode))
                            }
                        }
                    }
                    Divider()
                    Button(isKo ? "디스플레이 설정 열기…" : "Open Display Settings…") {
                        appDelegate()?.openSettings(to: FeatureSettingsDestination(.displayMode))
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 18)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(virtualDisplay.isTransitioning)
                .help(isKo ? "가상 디스플레이 해상도 빠르게 전환" : "Quick-switch virtual display resolution")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var tailscaleChip: some View {
        let isKo = l10n.language == .ko
        let selfIP = tailscale.snapshot.selfNode?.preferredIP
        let onlineCount = tailscale.snapshot.peers.filter(\.online).count
        let shareCount = tailscaleShare.activeShares.count
        let subtitle: String = {
            if shareCount > 0 {
                return isKo ? "공유 링크 \(shareCount)개 활성" : "\(shareCount) active link(s)"
            }
            return selfIP.map { "\($0) · \(onlineCount)" } ?? "Offline"
        }()
        return HStack(spacing: 6) {
            Button {
                if shareCount > 0 || selfIP == nil {
                    appDelegate()?.openSettings(to: FeatureSettingsDestination(.tailscaleQuick))
                } else if let selfIP {
                    tailscale.copyIP(selfIP)
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(shareCount > 0 ? Color.accentColor : (selfIP != nil ? Color.green : Color.secondary.opacity(0.45)))
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Tailscale")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(shareCount > 0 ? Color.accentColor : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.tailscaleQuick))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var menuBarOrganizerChip: some View {
        let isKo = l10n.language == .ko
        let active = menuBarOrganizer.isRunning
        let statusText: String = {
            if !active { return isKo ? "꺼짐 · 클릭해 켜기" : "Off · Tap to enable" }
            return menuBarOrganizer.isExpanded
                ? (isKo ? "펼침 · 클릭해 숨김" : "Expanded · Hide")
                : (isKo ? "숨김 · 클릭해 보기" : "Hidden · Reveal")
        }()
        return HStack(spacing: 6) {
            Button {
                if active {
                    menuBarOrganizer.toggle()
                } else {
                    UserDefaults.standard.set(true, forKey: DefaultsKey.menuBarOrganizerEnabled)
                    menuBarOrganizer.syncWithPreferences()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "menubar.rectangle")
                        .font(.system(size: 11))
                        .foregroundStyle(active ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(isKo ? "메뉴바 정리" : "Menu Bar")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(statusText)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.menuBarOrganizer))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var youtubeChip: some View {
        let isKo = l10n.language == .ko
        let subtitle: String = {
            switch youtube.state {
            case .installingEngine:
                return isKo ? "엔진 설치 중…" : "Installing…"
            case let .downloading(_, prog, _, idx, cnt, _):
                if let idx, let cnt, cnt > 1 {
                    if let prog { return "\(idx)/\(cnt) · \(Int(prog * 100))%" }
                    return "\(idx)/\(cnt)"
                }
                if let prog { return "\(Int(prog * 100))%" }
                return isKo ? "다운로드 중…" : "Downloading…"
            case let .finished(_, _, fileCount, _):
                return fileCount > 1
                    ? (isKo ? "\(fileCount)개 완료 · 열기" : "\(fileCount) done · Open")
                    : (isKo ? "완료 · 열기" : "Done · Open")
            case .failed:
                return isKo ? "실패 · 확인" : "Failed · Check"
            case .idle:
                return isKo ? "영상 · 음성 저장" : "Video · Audio"
            }
        }()
        return Button {
            if case let .finished(_, path, _, _) = youtube.state {
                youtube.revealInFinder(path: path)
            } else {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.youtubeDownloader))
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(youtube.state.isBusy ? Color.orange : Color.accentColor)
                VStack(alignment: .leading, spacing: 0) {
                    Text(isKo ? "유튜브 저장" : "YouTube DL")
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var pdfToolsChip: some View {
        let isKo = l10n.language == .ko
        let subtitle: String = {
            switch pdfTools.state {
            case let .working(label, _): return label
            case .finished: return isKo ? "완료 · 파일 보기" : "Done · Reveal"
            case .failed: return isKo ? "오류 · 확인" : "Error · Check"
            case .idle: return isKo ? "PDF 합치기·자르기 · 파일 변환" : "Merge/Split PDF · File Converter"
            }
        }()
        return Button {
            if case let .finished(_, paths) = pdfTools.state, let first = paths.first {
                pdfTools.revealInFinder(path: first)
            } else {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.pdfFileTools))
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
                    .foregroundStyle(pdfTools.state.isBusy ? Color.orange : Color.accentColor)
                VStack(alignment: .leading, spacing: 0) {
                    Text(isKo ? "PDF 편집 · 파일 변환" : "PDF & File Converter")
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var worldRadioChip: some View {
        let isKo = l10n.language == .ko
        let isPlaying = worldRadio.playbackState == .playing
        let stationName = worldRadio.currentStation?.name ?? (isKo ? "지구본 라디오 열기" : "Open World Radio")
        return HStack(spacing: 6) {
            Button {
                if worldRadio.currentStation != nil {
                    worldRadio.togglePlayPause()
                } else {
                    appDelegate()?.openSettings(to: FeatureSettingsDestination(.worldRadio))
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "globe.asia.australia.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(isPlaying ? Color.green : Color.accentColor)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(isKo ? "전세계 라디오" : "World Radio")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(stationName)
                            .font(.system(size: 9))
                            .foregroundStyle(isPlaying ? .green : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.worldRadio))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var aiPlaylistChip: some View {
        let isKo = l10n.language == .ko
        let isPlaying = aiPlaylist.playbackState == .playing
        let subtitle: String = {
            if let track = aiPlaylist.currentTrack {
                return track.title
            }
            if aiPlaylist.generationState.isBusy {
                return isKo ? "플레이리스트 생성 중…" : "Curating…"
            }
            return isKo ? "키워드로 음악 재생" : "Keyword music player"
        }()
        return HStack(spacing: 5) {
            Button {
                if aiPlaylist.currentTrack != nil {
                    aiPlaylist.togglePlayPause()
                } else {
                    appDelegate()?.openSettings(to: FeatureSettingsDestination(.aiPlaylistDJ))
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "music.note.list")
                        .font(.system(size: 11))
                        .foregroundStyle(isPlaying ? Color.green : Color.accentColor)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(isKo ? "AI 플레이리스트" : "AI Playlist")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 9))
                            .foregroundStyle(isPlaying ? .green : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            if aiPlaylist.currentTrack != nil {
                Button {
                    aiPlaylist.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.aiPlaylistDJ))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var qrCodeChip: some View {
        let isKo = l10n.language == .ko
        return Button {
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.qrCodeGenerator))
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "qrcode")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 0) {
                    Text(isKo ? "QR 코드 생성" : "QR Code")
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                    Text(isKo ? "링크 → QR 이미지" : "Link -> QR PNG")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var aiTokenBarChip: some View {
        let isKo = l10n.language == .ko
        let barOn = AITokenBarSupport.isEnabled()
        return Button {
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.aiTokenBar))
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 11))
                    .foregroundStyle(barOn ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(isKo ? "AI 토큰 · 한도 메뉴바" : "AI Token Menu Bar")
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                    Text(barOn
                         ? (isKo ? "메뉴바에 Claude · Codex 실시간 표시 중" : "Live in menu bar (Claude · Codex)")
                         : (isKo ? "클릭해 메뉴바 AI 토큰 게이지 켜기" : "Tap to show AI quota bar in menu bar"))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var skyObservatoryChip: some View {
        let sky = FeatureStrings.skyObservatory(l10n.language)
        let active = skyObservatory.isWallpaperRunning
        return HStack(spacing: 5) {
            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.skyObservatory))
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(active ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(sky.pageTitle)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(active
                             ? sky.modeLabel(skyObservatory.config.wallpaperMode)
                             : sky.chipStatusReady)
                            .font(.system(size: 9))
                            .foregroundStyle(active ? Color.accentColor : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                skyObservatory.startScreenSaver(preview: true)
            } label: {
                Image(systemName: "sparkles.tv")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(sky.startScreenSaverButton)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var winampChip: some View {
        let isKo = l10n.language == .ko
        let active = winamp.isPlaying
        return HStack(spacing: 5) {
            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.winampPlayer))
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "hifispeaker.2.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(active ? Color.green : Color.accentColor)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(isKo ? "MacAmp 플레이어" : "MacAmp Player")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(winamp.currentTrack?.title ?? (isKo ? "클래식 MP3 · 10밴드 EQ" : "Classic MP3 · 10-band EQ"))
                            .font(.system(size: 9))
                            .foregroundStyle(active ? Color.green : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                if winamp.isFloatingWindowOpen {
                    winamp.closeFloatingWindow()
                } else {
                    winamp.openFloatingWindow()
                }
            } label: {
                Image(systemName: winamp.isFloatingWindowOpen ? "macwindow.on.rectangle" : "macwindow")
                    .font(.system(size: 10))
                    .foregroundStyle(winamp.isFloatingWindowOpen ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .help(isKo ? "미니 창 열기/닫기" : "Toggle floating player")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var cloudDriveChip: some View {
        let isKo = l10n.language == .ko
        let connectedCount = cloudDrive.accounts.filter {
            if case .connected = cloudDrive.states[$0.id] { return true }
            return false
        }.count
        return HStack(spacing: 5) {
            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.cloudDriveMount))
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "externaldrive.connected.to.line.below.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(connectedCount > 0 ? Color.green : Color.accentColor)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(isKo ? "클라우드 드라이브" : "Cloud Drive")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(connectedCount > 0
                             ? (isKo ? "\(connectedCount)개 연결됨" : "\(connectedCount) mounted")
                             : (isKo ? "Google Drive 마운트" : "Google Drive Mount"))
                            .font(.system(size: 9))
                            .foregroundStyle(connectedCount > 0 ? Color.green : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            if connectedCount > 0 {
                Button {
                    cloudDrive.openMountsRootInFinder()
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(isKo ? "Finder에서 열기" : "Open in Finder")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
