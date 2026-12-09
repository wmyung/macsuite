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

    @AppStorage(DefaultsKey.panelQuickStripHiddenIDs) private var hiddenIDsRaw = ""
    @AppStorage(DefaultsKey.panelQuickStripOrder) private var customOrderRaw = ""
    @State private var isEditingQuickStrip = false

    private var availableItems: Set<QuickStripItemID> {
        Set(QuickStripItemID.allCases.filter { $0.feature.isAvailable })
    }

    private var hasAnyItem: Bool {
        !availableItems.isEmpty
    }

    private var partitioned: (pinned: [QuickStripItemID], overflow: [QuickStripItemID]) {
        QuickStripSupport.partitionItems(
            available: availableItems,
            hiddenRaw: hiddenIDsRaw,
            customOrderRaw: customOrderRaw
        )
    }

    private var shouldShowCloudDriveQuickBar: Bool {
        guard AppFeature.cloudDriveMount.isAvailable else { return false }
        let hasAny = !cloudDrive.accounts.isEmpty || !cloudDrive.officialGoogleDrives.isEmpty
        guard hasAny else { return false }
        let anyMounted = cloudDrive.accounts.contains { cloudDrive.states[$0.id]?.isMounted == true }
            || !cloudDrive.officialGoogleDrives.isEmpty
        return partitioned.pinned.contains(.cloudDriveMount) || anyMounted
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

                quickStripHeaderBar

                if isEditingQuickStrip {
                    quickStripCustomizerCard
                }

                let rows = QuickStripSupport.pairRows(partitioned.pinned)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 6) {
                        ForEach(row) { item in
                            chipView(for: item)
                        }
                    }
                }

                if shouldShowCloudDriveQuickBar {
                    cloudDriveQuickBar
                }
            }
        }
    }

    private var quickStripHeaderBar: some View {
        let isKo = l10n.language == .ko
        let overflow = partitioned.overflow
        return HStack(spacing: 6) {
            Text(isKo ? "즐겨찾기" : "Favorites")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if !overflow.isEmpty {
                Menu {
                    ForEach(overflow) { item in
                        Button {
                            openFeature(for: item)
                        } label: {
                            Label(item.label(korean: isKo), systemImage: item.sfSymbol)
                        }
                    }
                    Divider()
                    Button {
                        isEditingQuickStrip = true
                    } label: {
                        Label(isKo ? "빠른 메뉴 구성 편집…" : "Customize Quick Menu…", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 10))
                        Text(isKo ? "더보기 (\(overflow.count))" : "More (\(overflow.count))")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(isKo ? "숨겨둔 기능 메뉴에서 바로 열기" : "Open hidden tools from menu")
            }

            Button {
                isEditingQuickStrip.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: isEditingQuickStrip ? "checkmark" : "slider.horizontal.3")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(isEditingQuickStrip ? (isKo ? "완료" : "Done") : (isKo ? "편집" : "Edit"))
                        .font(.system(size: 9.5, weight: .medium))
                }
                .foregroundStyle(isEditingQuickStrip ? Color.white : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    isEditingQuickStrip ? Color.accentColor : Color.primary.opacity(0.05),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help(isKo ? "빠른 메뉴에 올릴 항목 선택 및 순서 변경" : "Choose which tiles appear in Quick Menu and reorder")
        }
    }

    private var quickStripCustomizerCard: some View {
        let isKo = l10n.language == .ko
        let available = availableItems
        let ordered = QuickStripSupport.orderedAvailableItems(available: available, customOrderRaw: customOrderRaw)
        let hiddenSet = Set(QuickStripSupport.decodeIDs(hiddenIDsRaw))

        return VStack(alignment: .leading, spacing: 6) {
            Text(isKo
                 ? "자주 쓰는 항목만 체크해 위 화면에 올리세요. 해제한 항목은 ‘더보기’ 메뉴에서 바로 열 수 있습니다."
                 : "Check favorites to pin them above. Unchecked tools stay accessible in the ‘More’ menu.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(spacing: 3) {
                    ForEach(Array(ordered.enumerated()), id: \.element) { idx, item in
                        let isPinned = !hiddenSet.contains(item)
                        HStack(spacing: 6) {
                            Button {
                                hiddenIDsRaw = QuickStripSupport.toggleHidden(item, hiddenRaw: hiddenIDsRaw)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isPinned ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 11))
                                        .foregroundStyle(isPinned ? Color.accentColor : .secondary)
                                    Image(systemName: item.sfSymbol)
                                        .font(.system(size: 10))
                                        .foregroundStyle(isPinned ? .primary : .secondary)
                                        .frame(width: 14)
                                    Text(item.label(korean: isKo))
                                        .font(.system(size: 10, weight: isPinned ? .medium : .regular))
                                        .foregroundStyle(isPinned ? .primary : .secondary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                            }
                            .buttonStyle(.plain)

                            HStack(spacing: 2) {
                                Button {
                                    customOrderRaw = QuickStripSupport.moveItem(
                                        item,
                                        delta: -1,
                                        available: available,
                                        customOrderRaw: customOrderRaw
                                    )
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .frame(width: 16, height: 16)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(idx == 0 ? .quaternary : .secondary)
                                .disabled(idx == 0)

                                Button {
                                    customOrderRaw = QuickStripSupport.moveItem(
                                        item,
                                        delta: 1,
                                        available: available,
                                        customOrderRaw: customOrderRaw
                                    )
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .frame(width: 16, height: 16)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(idx == ordered.count - 1 ? .quaternary : .secondary)
                                .disabled(idx == ordered.count - 1)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3.5)
                        .background(
                            isPinned ? Color.accentColor.opacity(0.08) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                    }
                }
            }
            .frame(maxHeight: 190)

            HStack(spacing: 6) {
                Button(isKo ? "전체 올리기" : "Show All") {
                    hiddenIDsRaw = ""
                }
                .controlSize(.mini)
                .disabled(hiddenIDsRaw.isEmpty)

                Button(isKo ? "순서 초기화" : "Reset Order") {
                    customOrderRaw = ""
                }
                .controlSize(.mini)
                .disabled(customOrderRaw.isEmpty)

                Spacer()

                Button(isKo ? "완료" : "Done") {
                    isEditingQuickStrip = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    @ViewBuilder
    private func chipView(for item: QuickStripItemID) -> some View {
        switch item {
        case .tailIME: tailIMEChip
        case .bluetoothAudio: bluetoothChip
        case .displayMode: displayChip
        case .tailscaleQuick: tailscaleChip
        case .menuBarOrganizer: menuBarOrganizerChip
        case .youtubeDownloader: youtubeChip
        case .pdfFileTools: pdfToolsChip
        case .worldRadio: worldRadioChip
        case .aiPlaylistDJ: aiPlaylistChip
        case .qrCodeGenerator: qrCodeChip
        case .winampPlayer: winampChip
        case .cloudDriveMount: cloudDriveChip
        case .aiTokenBar: aiTokenBarChip
        case .skyObservatory: skyObservatoryChip
        }
    }

    private func openFeature(for item: QuickStripItemID) {
        switch item {
        case .tailIME:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.tailIME))
        case .bluetoothAudio:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.bluetoothAudio))
        case .displayMode:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.displayMode))
        case .tailscaleQuick:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.tailscaleQuick))
        case .menuBarOrganizer:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.menuBarOrganizer))
        case .youtubeDownloader:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.youtubeDownloader))
        case .pdfFileTools:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.pdfFileTools))
        case .worldRadio:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.worldRadio))
        case .aiPlaylistDJ:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.aiPlaylistDJ))
        case .qrCodeGenerator:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.qrCodeGenerator))
        case .winampPlayer:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.winampPlayer))
        case .cloudDriveMount:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.cloudDriveMount))
        case .aiTokenBar:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.aiTokenBar))
        case .skyObservatory:
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.skyObservatory))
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
            case .idle: return isKo ? "편집·챕터 분할 · 압축·변환" : "Edit/Chapters · Archive · Convert"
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
                    Text(isKo ? "PDF 편집 · 변환 · 압축" : "PDF, Convert & Archive")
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
        let connectedAccounts = cloudDrive.accounts.filter {
            cloudDrive.states[$0.id]?.isMounted == true
        }
        let connectedCount = connectedAccounts.count
        let officialCount = cloudDrive.officialGoogleDrives.count
        let totalActive = connectedCount + officialCount
        return HStack(spacing: 5) {
            Button {
                if totalActive == 1 {
                    if let single = connectedAccounts.first {
                        cloudDrive.openAccountInFinder(single)
                    } else if let singleOfficial = cloudDrive.officialGoogleDrives.first {
                        cloudDrive.openOfficialGoogleDrive(singleOfficial)
                    }
                } else if totalActive > 1 {
                    let allInsideCloudDrives = (officialCount == 0) && !connectedAccounts.contains { $0.provider == .smb }
                    if allInsideCloudDrives {
                        cloudDrive.openMountsRootInFinder()
                    } else {
                        appDelegate()?.openSettings(to: FeatureSettingsDestination(.cloudDriveMount))
                    }
                } else {
                    appDelegate()?.openSettings(to: FeatureSettingsDestination(.cloudDriveMount))
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "externaldrive.connected.to.line.below.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(totalActive > 0 ? Color.green : Color.accentColor)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(isKo ? "클라우드 드라이브" : "Cloud Drive")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(totalActive > 0
                             ? (isKo ? "\(totalActive)개 연결됨 · 클릭해 열기" : "\(totalActive) ready · Open")
                             : (isKo ? "SMB · SFTP · WebDAV · S3" : "SMB · SFTP · WebDAV · S3"))
                            .font(.system(size: 9))
                            .foregroundStyle(totalActive > 0 ? Color.green : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.cloudDriveMount))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(isKo ? "클라우드 · 네트워크 드라이브 설정" : "Cloud & Network Drive Settings")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var cloudDriveQuickBar: some View {
        let isKo = l10n.language == .ko
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(cloudDrive.officialGoogleDrives) { drive in
                    Button {
                        cloudDrive.openOfficialGoogleDrive(drive)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "icloud.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(Color.green)
                            Text(drive.label.split(separator: "@").first.map(String.init) ?? drive.label)
                                .font(.system(size: 9.5, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "folder.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(Color.accentColor)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(isKo ? "공식 Google Drive(\(drive.label)) Finder에서 열기" : "Open Official Google Drive (\(drive.label)) in Finder")
                }

                ForEach(cloudDrive.accounts) { account in
                    let state = cloudDrive.states[account.id] ?? .disconnected
                    let isMounted = state.isMounted
                    let isBusy = state.isBusy
                    let isErr: Bool = {
                        if case .error = state { return true }
                        return false
                    }()
                    Button {
                        if isMounted {
                            cloudDrive.openAccountInFinder(account)
                        } else if !isBusy {
                            cloudDrive.mount(accountID: account.id, openFinderOnSuccess: true)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(isMounted ? Color.green : (isErr ? Color.orange : Color.secondary.opacity(0.45)))
                                .frame(width: 6, height: 6)
                            Text(account.displayName)
                                .font(.system(size: 9.5, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: isMounted ? "folder.fill" : (isBusy ? "hourglass" : "bolt.fill"))
                                .font(.system(size: 8.5))
                                .foregroundStyle(isMounted ? Color.accentColor : .secondary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(
                            (isMounted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05)),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .help(isMounted
                          ? (isKo ? "Finder에서 ‘\(account.displayName)’ 열기" : "Open ‘\(account.displayName)’ in Finder")
                          : (isKo ? "‘\(account.displayName)’ 연결 후 Finder로 열기" : "Connect ‘\(account.displayName)’ and open in Finder"))
                }
            }
        }
    }
}
