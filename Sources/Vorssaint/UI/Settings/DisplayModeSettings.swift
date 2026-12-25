// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CoreGraphics
import SwiftUI

/// Pure-SwiftUI pill segmented selector avoiding macOS 26's leaking AppKit `SystemSegmentedControl`
/// `ObservationRegistrar` tracking graph while preserving accessibility and keyboard navigation.
private struct DisplaySegmentedChoice<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let label: String
        var id: Value { value }
    }

    @Binding var selection: Value
    let options: [Option]
    let accessibilityGroupLabel: String
    var disabled: Bool = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                Button {
                    guard !disabled, selection != option.value else { return }
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? Color.white : (disabled ? Color.secondary.opacity(0.6) : Color.primary))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? (disabled ? Color.secondary.opacity(0.45) : Color.accentColor) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityGroupLabel)
        .onMoveCommand { direction in
            guard !disabled, let idx = options.firstIndex(where: { $0.value == selection }) else { return }
            switch direction {
            case .left:
                if idx > 0 { selection = options[idx - 1].value }
            case .right:
                if idx + 1 < options.count { selection = options[idx + 1].value }
            default:
                break
            }
        }
    }
}

/// Settings page for Display Resolution, HiDPI scaling, Refresh Rate, Rotation,
/// and built-in Headless Virtual Display (no hardware dummy plug required).
struct DisplayModeSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = DisplayModeService.shared
    @ObservedObject private var virtualDisplay = VirtualDisplayService.shared
    @AppStorage(DefaultsKey.displayModeShowStandard) private var showStandard = false

    @State private var selectedCategory: VirtualDisplayAspectCategory = .ultrawide21x9
    @State private var customWidthText: String = "3440"
    @State private var customHeightText: String = "1440"

    private var strings: DisplayModeStrings { FeatureStrings.displayMode(l10n.language) }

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
                    Button(strings.refreshButton) {
                        service.refresh()
                        virtualDisplay.reconcileNow()
                        TailscaleDisplayService.shared.refreshEnvironment()
                    }
                }

                if let pending = service.pendingRevert {
                    revertBanner(pending)
                }

                if let err = service.lastError ?? virtualDisplay.lastError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let note = virtualDisplay.statusNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if virtualDisplay.isSupported {
                    virtualDisplayCard
                    TailscaleDisplayCardView(strings: strings)
                }

                SettingsCard {
                    SettingsRow(symbol: "sparkles.rectangle.stack", title: strings.showStandardModes) {
                        Toggle(strings.showStandardModes, isOn: $showStandard)
                            .labelsHidden()
                    }
                }

                if service.displays.isEmpty {
                    SettingsCard {
                        Text(strings.noDisplays)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(service.displays) { display in
                        displayCard(display)
                    }
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            service.refresh()
        }
    }

    // MARK: - Headless Virtual Display Card

    private var virtualDisplayCard: some View {
        let isKo = l10n.language == .ko
        let activeDisplay = virtualDisplay.activeDisplayID.flatMap { id in
            service.displays.first(where: { $0.displayID == id })
        }
        let liveWidth = activeDisplay?.currentMode?.logicalWidth ?? virtualDisplay.targetWidth
        let liveHeight = activeDisplay?.currentMode?.logicalHeight ?? virtualDisplay.targetHeight
        let liveHiDPI = activeDisplay?.currentMode?.isHiDPI ?? virtualDisplay.targetHiDPI
        let liveHz = activeDisplay?.currentMode?.roundedHz ?? virtualDisplay.targetHz
        let liveBackingW = liveHiDPI ? liveWidth * 2 : liveWidth
        let liveBackingH = liveHiDPI ? liveHeight * 2 : liveHeight

        let statusColor: Color = {
            if virtualDisplay.isTemporarilyDisconnected { return .orange }
            if virtualDisplay.isHiDPIMirroringActive { return .indigo }
            if virtualDisplay.isActive { return .green }
            if virtualDisplay.activationMode == .autoWhenHeadless { return .blue }
            return .secondary
        }()
        let statusText: String = {
            if virtualDisplay.isTransitioning {
                return isKo ? "전환 중…" : "Switching…"
            }
            if virtualDisplay.isTemporarilyDisconnected {
                return isKo ? "일시 분리됨" : "Paused"
            }
            if virtualDisplay.isHiDPIMirroringActive {
                let summary = activeDisplay?.currentMode?.shortSummary
                    ?? "\(liveWidth)×\(liveHeight) HiDPI"
                return isKo ? "HiDPI 미러링 · \(summary)" : "HiDPI Mirror · \(summary)"
            }
            if virtualDisplay.isActive {
                let summary = activeDisplay?.currentMode?.shortSummary
                    ?? "\(liveWidth)×\(liveHeight) \(liveHiDPI ? "HiDPI" : "1x") · \(liveHz)Hz"
                return isKo ? "활성 · \(summary)" : "Active · \(summary)"
            }
            if virtualDisplay.activationMode == .autoWhenHeadless && virtualDisplay.physicalDisplayCount > 0 {
                return isKo
                    ? "대기 중 (물리 모니터 \(virtualDisplay.physicalDisplayCount)대 활성)"
                    : "Standby (\(virtualDisplay.physicalDisplayCount) physical display active)"
            }
            return isKo ? "꺼짐" : "Off"
        }()

        return SettingsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "rectangle.dashed.badge.record")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isKo ? "가상 디스플레이 · 외장 모니터 HiDPI 미러링" : "Virtual Display & External HiDPI Mirroring")
                            .font(.headline)
                        Text(isKo
                             ? "모니터 없이 원격 해상도(21:9·32:9·4K)를 만들거나, 1080p·QHD·와이드 외장 모니터에 가상 화면을 미러링해 선명한 HiDPI 스케일링을 적용합니다."
                             : "Create headless remote screens (21:9/32:9/4K) or mirror a physical external monitor onto a 2× HiDPI virtual display for crisp scaling.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)
                        Text(statusText)
                            .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(statusColor.opacity(0.12), in: Capsule())
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow(
                        symbol: "power",
                        title: strings.virtualActivationModeLabel,
                        caption: virtualDisplay.activationMode.caption(korean: isKo)
                    ) {
                        DisplaySegmentedChoice(
                            selection: Binding(
                                get: { virtualDisplay.activationMode },
                                set: { virtualDisplay.setActivationMode($0) }
                            ),
                            options: VirtualDisplayActivationMode.allCases.map {
                                .init(value: $0, label: $0.label(korean: isKo))
                            },
                            accessibilityGroupLabel: isKo ? "가상 디스플레이 동작 방식" : "Virtual display activation mode",
                            disabled: virtualDisplay.isTransitioning
                        )
                        .frame(width: 310)
                    }
                }

                Divider()

                // Aspect ratio tabs + 1-click preset grid
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(isKo ? "해상도 프리셋 (클릭 시 15초 자동 복구 안전 전환)" : "Resolution Presets (Protected by 15s Auto-Revert)")
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Text(isKo
                             ? "전송 프레임: \(liveBackingW)×\(liveBackingH)px"
                             : "Frame: \(liveBackingW)×\(liveBackingH)px")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(liveBackingW > 4096 ? .orange : .secondary)
                    }

                    let virtualRecents = service.virtualDisplayRecentFavorites
                    if !virtualRecents.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 5) {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                Text(isKo ? "최근 선택 즐겨찾기" : "Recent Favorites")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            let recentCols = [GridItem(.adaptive(minimum: 156), spacing: 6)]
                            LazyVGrid(columns: recentCols, spacing: 6) {
                                ForEach(virtualRecents) { fav in
                                    let isSelected = liveWidth == fav.logicalWidth
                                        && liveHeight == fav.logicalHeight
                                        && liveHiDPI == fav.isHiDPI
                                    let fitsTier: Bool = {
                                        guard let tier = virtualDisplay.activeMaxPixelTier else { return true }
                                        return UInt32(fav.logicalWidth) <= tier.maxPixelsWide
                                            && UInt32(fav.logicalHeight) <= tier.maxPixelsHigh
                                    }()
                                    HStack(spacing: 4) {
                                        Button {
                                            virtualDisplay.selectRecentFavorite(fav)
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "star.fill")
                                                    .font(.system(size: 9))
                                                    .foregroundStyle(isSelected ? Color.accentColor : Color.orange)
                                                Text(fav.resolutionLabel)
                                                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                                                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                                    .lineLimit(1)
                                                Spacer(minLength: 2)
                                                Text(fav.isHiDPI ? "HiDPI" : "1x")
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .padding(.horizontal, 4)
                                                    .padding(.vertical, 1)
                                                    .background(
                                                        (fav.isHiDPI ? Color.accentColor : Color.secondary).opacity(0.15),
                                                        in: Capsule()
                                                    )
                                                    .foregroundStyle(fav.isHiDPI ? Color.accentColor : Color.secondary)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(virtualDisplay.isTransitioning || !fitsTier)

                                        Button {
                                            service.removeRecentFavorite(
                                                resolutionKey: fav.resolutionKey,
                                                forBucketKey: DisplayModeRecentFavoritesStore.virtualDisplayBucketKey
                                            )
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8.5, weight: .semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                        .buttonStyle(.plain)
                                        .help(isKo ? "즐겨찾기에서 제거" : "Remove from favorites")
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(isSelected ? Color.accentColor.opacity(0.13) : Color.orange.opacity(0.07))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(
                                                isSelected ? Color.accentColor : Color.orange.opacity(0.24),
                                                lineWidth: isSelected ? 1.4 : 1
                                            )
                                    )
                                    .opacity(fitsTier ? 1.0 : 0.45)
                                }
                            }
                        }
                    }

                    DisplaySegmentedChoice(
                        selection: $selectedCategory,
                        options: VirtualDisplayAspectCategory.allCases.map {
                            .init(value: $0, label: $0.label(korean: isKo))
                        },
                        accessibilityGroupLabel: isKo ? "화면 비율 분류" : "Aspect ratio category"
                    )

                    if selectedCategory == .custom {
                        customResolutionBuilder(isKo: isKo, liveWidth: liveWidth, liveHeight: liveHeight)
                    } else {
                        let presets = VirtualDisplayPresetCatalog.presets(in: selectedCategory)
                        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(presets) { preset in
                                presetTile(
                                    preset: preset,
                                    isSelected: liveWidth == preset.width && liveHeight == preset.height,
                                    isKo: isKo
                                )
                            }
                        }
                    }
                }

                Divider()

                // HiDPI & Refresh rate & Utilities
                SettingsRow(
                    symbol: "sparkles",
                    title: strings.virtualHiDPILabel,
                    caption: isKo
                        ? "켜면 글씨가 선명해지지만 전송 픽셀이 4배(가로×2)로 늘어나며, 가로 4096px 초과는 RustDesk 대역폭·인코더 부하가 커질 수 있습니다."
                        : "Sharpens text at 2× pixel density. Backing widths over 4096px increase RustDesk encoder load and bandwidth."
                ) {
                    Toggle(strings.virtualHiDPILabel, isOn: Binding(
                        get: { liveHiDPI },
                        set: { virtualDisplay.setHiDPI($0) }
                    ))
                    .labelsHidden()
                    .disabled(virtualDisplay.isTransitioning)
                }

                SettingsRow(
                    symbol: "speedometer",
                    title: strings.virtualRefreshRateLabel,
                    caption: isKo
                        ? "원격 데스크톱에서는 60 Hz가 가장 안정적이고 효율적입니다."
                        : "60 Hz is recommended for remote desktop stability and efficiency."
                ) {
                    DisplaySegmentedChoice(
                        selection: Binding(
                            get: { liveHz >= 100 ? 120 : 60 },
                            set: { virtualDisplay.setRefreshRate($0) }
                        ),
                        options: [
                            .init(value: 60, label: "60 Hz"),
                            .init(value: 120, label: "120 Hz"),
                        ],
                        accessibilityGroupLabel: isKo ? "가상 디스플레이 주사율" : "Virtual refresh rate",
                        disabled: virtualDisplay.isTransitioning
                    )
                    .frame(width: 148)
                }

                SettingsRow(
                    symbol: "moon.zzz",
                    title: strings.virtualSleepProtectLabel,
                    caption: isKo
                        ? "Mac 잠자기 진입 시 가상 화면과 미러링을 안전하게 해제하고, 깨어난 뒤 자동 복원해 검은 화면·창 깨짐을 방지합니다."
                        : "Cleanly disconnects the virtual display and any mirror before sleep, then restores after wake to prevent macOS black-screen or WindowServer wake bugs."
                ) {
                    Toggle(isKo ? "잠자기 보호" : "Sleep Protection", isOn: Binding(
                        get: { virtualDisplay.disconnectOnSleepEnabled },
                        set: { virtualDisplay.setDisconnectOnSleep($0) }
                    ))
                    .labelsHidden()
                }

                Divider()

                hiDPIMirroringSection(isKo: isKo, liveWidth: liveWidth, liveHeight: liveHeight)

                Divider()

                HStack(spacing: 8) {
                    if virtualDisplay.activationMode != .off {
                        Button {
                            virtualDisplay.toggleTemporaryDisconnect()
                        } label: {
                            Label(
                                virtualDisplay.isTemporarilyDisconnected
                                    ? (isKo ? "가상 화면 다시 연결" : "Reconnect Virtual Display")
                                    : (isKo ? "일시 연결 해제" : "Disconnect Temporarily"),
                                systemImage: virtualDisplay.isTemporarilyDisconnected ? "cable.connector" : "eject"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(virtualDisplay.isTransitioning)
                    }

                    if virtualDisplay.isActive && virtualDisplay.physicalDisplayCount > 0 {
                        let isMain = virtualDisplay.activeDisplayID.map { CGDisplayIsMain($0) != 0 } ?? false
                        Button {
                            virtualDisplay.makeVirtualDisplayMain()
                        } label: {
                            Label(
                                isMain
                                    ? (isKo ? "현재 주 디스플레이" : "Already Main Display")
                                    : (isKo ? "가상 화면을 주 디스플레이로 설정" : "Make Virtual Display Main"),
                                systemImage: "star.fill"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isMain || virtualDisplay.isTransitioning)
                    }

                    Button {
                        virtualDisplay.resetToSafeDefault()
                    } label: {
                        Label(isKo ? "안전 해상도 (1920×1080)" : "Safe 1920×1080", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(virtualDisplay.isTransitioning)

                    Spacer()
                }

                Text(isKo
                     ? "안내: 가상 디스플레이는 macOS 로그인 후 MacSuite 실행 중에만 활성화됩니다. 재부팅 직후 로그인 화면이나 FileVault 잠금 화면에서는 macOS 기본 화면(환경에 따라 다름)이 사용됩니다."
                     : "Note: Virtual displays are active while logged in with MacSuite running. At the pre-login or FileVault screen after reboot, macOS uses its built-in display behavior (varies by system).")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func hiDPIMirroringSection(isKo: Bool, liveWidth: Int, liveHeight: Int) -> some View {
        let externalPhysicals = service.displays.filter { !$0.isVirtualDisplay && !$0.isBuiltIn }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.on.rectangle.angled")
                    .foregroundStyle(virtualDisplay.isHiDPIMirroringActive ? Color.indigo : Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isKo ? "외장 모니터 선명한 HiDPI 미러링" : "Crisp External Monitor HiDPI Mirroring")
                        .font(.callout.weight(.semibold))
                    Text(isKo
                         ? "macOS가 HiDPI를 제한하는 1080p·QHD·와이드 외장 모니터를 가상 화면에 미러링해 2배 밀도(2× HiDPI)로 선명하게 렌더링합니다."
                         : "Mirrors a non-HiDPI 1080p, QHD, or ultrawide external monitor onto the HiDPI virtual display for smooth 2× HiDPI text rendering.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if virtualDisplay.isHiDPIMirroringActive {
                    Button {
                        virtualDisplay.disableHiDPIMirroring()
                    } label: {
                        Label(isKo ? "미러링 해제" : "Unmirror", systemImage: "xmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(virtualDisplay.isTransitioning)
                }
            }

            if virtualDisplay.isHiDPIMirroringActive {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.indigo)
                        .font(.caption)
                    Text(isKo
                         ? "미러링 활성: \(virtualDisplay.mirroredPhysicalDisplayName) (\(virtualDisplay.mirroredNativeWidth)×\(virtualDisplay.mirroredNativeHeight) 패널)"
                         : "Mirroring active: \(virtualDisplay.mirroredPhysicalDisplayName) (\(virtualDisplay.mirroredNativeWidth)×\(virtualDisplay.mirroredNativeHeight) panel)")
                        .font(.caption.weight(.medium))
                }
                let steps = virtualDisplay.mirrorScaleSteps
                if !steps.isEmpty {
                    let cols = [GridItem(.adaptive(minimum: 118), spacing: 8)]
                    LazyVGrid(columns: cols, spacing: 8) {
                        ForEach(steps) { step in
                            let selected = liveWidth == step.width && liveHeight == step.height
                            Button {
                                virtualDisplay.applyHiDPIMirrorScaleStep(step)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Text(step.percentLabel)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(selected ? Color.indigo : Color.primary)
                                        Spacer(minLength: 2)
                                        Text("HiDPI")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(.indigo)
                                    }
                                    Text(step.resolutionLabel)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(selected ? Color.indigo.opacity(0.14) : Color.primary.opacity(0.04))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(selected ? Color.indigo : Color.primary.opacity(0.08), lineWidth: selected ? 1.4 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(virtualDisplay.isTransitioning)
                        }
                    }
                }
            } else if !externalPhysicals.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(externalPhysicals) { monitor in
                        let native = nativePixelSize(for: monitor)
                        HStack(spacing: 8) {
                            Image(systemName: "display")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(monitor.name)
                                    .font(.callout.weight(.medium))
                                Text(isKo
                                     ? "패널 \(native.width)×\(native.height) · \(monitor.hasHiDPIModes ? "기본 HiDPI 있음" : "기본 HiDPI 없음 (권장)")"
                                     : "Panel \(native.width)×\(native.height) · \(monitor.hasHiDPIModes ? "Native HiDPI available" : "No native HiDPI (Recommended)")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                virtualDisplay.enableHiDPIMirroring(
                                    for: monitor.displayID,
                                    displayName: monitor.name,
                                    nativePixelWidth: native.width,
                                    nativePixelHeight: native.height
                                )
                            } label: {
                                Label(isKo ? "HiDPI 미러링 시작" : "Enable HiDPI Mirror", systemImage: "sparkles.tv")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(virtualDisplay.isTransitioning || native.width < VirtualDisplayCustomResolution.minWidth)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                    }
                }
            } else {
                Text(isKo
                     ? "연결된 물리 외장 모니터가 감지되면 이곳에서 원클릭으로 HiDPI 미러링을 시작할 수 있습니다."
                     : "Connect a physical external monitor to enable 1-click HiDPI mirroring here.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func nativePixelSize(for display: ManagedDisplayInfo) -> (width: Int, height: Int) {
        if let native = display.allModes.first(where: \.isNative) {
            return (native.pixelWidth, native.pixelHeight)
        }
        if let largest = display.allModes.max(by: { ($0.pixelWidth * $0.pixelHeight) < ($1.pixelWidth * $1.pixelHeight) }) {
            return (largest.pixelWidth, largest.pixelHeight)
        }
        if let cur = display.currentMode {
            return (cur.pixelWidth, cur.pixelHeight)
        }
        return (1920, 1080)
    }

    private func presetTile(preset: VirtualDisplayPreset, isSelected: Bool, isKo: Bool) -> some View {
        let fitsActiveTier: Bool = {
            guard let tier = virtualDisplay.activeMaxPixelTier else { return true }
            return UInt32(preset.width) <= tier.maxPixelsWide && UInt32(preset.height) <= tier.maxPixelsHigh
        }()
        let effectiveHiDPI: Bool = {
            guard preset.defaultHiDPI else { return false }
            guard let tier = virtualDisplay.activeMaxPixelTier else { return true }
            return UInt32(preset.width * 2) <= tier.maxPixelsWide
                && UInt32(preset.height * 2) <= tier.maxPixelsHigh
        }()
        let px = preset.backingPixels(hiDPI: effectiveHiDPI)
        let isHeavy = preset.isHeavyForRemote(hiDPI: effectiveHiDPI)
        return Button {
            virtualDisplay.selectPreset(preset, hiDPI: effectiveHiDPI)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(preset.resolutionLabel)
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    Spacer(minLength: 4)
                    Text(effectiveHiDPI ? "HiDPI" : "1x")
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            (effectiveHiDPI ? Color.accentColor : Color.secondary).opacity(0.15),
                            in: Capsule()
                        )
                        .foregroundStyle(effectiveHiDPI ? Color.accentColor : Color.secondary)
                    if isHeavy {
                        Text(isKo ? "고부하" : "Heavy")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
                HStack(spacing: 4) {
                    Text(preset.subtitle(korean: isKo))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if effectiveHiDPI {
                        Text("\(px.width)×\(px.height)px")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
            )
            .opacity(fitsActiveTier ? 1.0 : 0.45)
        }
        .buttonStyle(.plain)
        .disabled(virtualDisplay.isTransitioning || !fitsActiveTier)
        .help(fitsActiveTier ? "" : (isKo ? "현재 Mac GPU 가상 화면 최대 해상도 한도를 초과합니다." : "Exceeds this Mac's active virtual display pixel limit."))
    }

    private func customResolutionBuilder(isKo: Bool, liveWidth: Int, liveHeight: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(isKo ? "가로 (예: 3440)" : "Width", text: $customWidthText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Text("×")
                    .foregroundStyle(.secondary)
                TextField(isKo ? "세로 (예: 1440)" : "Height", text: $customHeightText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Button(isKo ? "추가 및 적용" : "Add & Apply") {
                    _ = virtualDisplay.addAndApplyCustomResolution(
                        widthText: customWidthText,
                        heightText: customHeightText
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(virtualDisplay.isTransitioning)
                Spacer()
            }

            Text(isKo
                 ? "800×500 ~ 7680×4320 범위(가로 짝수 픽셀)에서 사용자 지정 해상도를 추가할 수 있습니다. 새 해상도를 추가하면 가상 화면이 잠시 재초기화되며 15초 자동 복구가 적용됩니다."
                 : "Enter custom sizes between 800×500 and 7680×4320 (even width). New sizes recreate the virtual display cleanly with 15s automatic rollback.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !virtualDisplay.customResolutions.isEmpty {
                let columns = [GridItem(.adaptive(minimum: 150), spacing: 8)]
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(virtualDisplay.customResolutions) { custom in
                        let isSelected = liveWidth == custom.width && liveHeight == custom.height
                        HStack(spacing: 6) {
                            Button {
                                virtualDisplay.applyCustomResolution(custom)
                            } label: {
                                Text(custom.resolutionLabel)
                                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .disabled(virtualDisplay.isTransitioning)

                            Button {
                                virtualDisplay.removeCustomResolution(custom)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(virtualDisplay.isTransitioning)
                            .help(isKo ? "삭제" : "Remove")
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.2)
                        )
                    }
                }
            }
        }
    }

    // MARK: - Revert Banner & Connected Display Cards

    private func revertBanner(_ pending: PendingDisplayRevert) -> some View {
        SettingsCard {
            HStack(spacing: 12) {
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.title3)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pending.displayName).font(.headline)
                    Text(String(format: strings.revertBannerFormat, pending.secondsRemaining))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(strings.revertNowButton) { service.revertPendingModeNow() }
                Button(strings.keepButton) { service.keepPendingMode() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func displayCard(_ display: ManagedDisplayInfo) -> some View {
        let filteredModes = DisplayModeCatalog.deduplicateAndSort(
            display.allModes,
            includeStandard: showStandard || !display.hasHiDPIModes || display.isVirtualDisplay
        )
        let choices = DisplayModeCatalog.distinctResolutionChoices(
            from: filteredModes,
            preferredHz: display.currentMode?.roundedHz
        )
        let currentKey = display.currentMode?.resolutionKey ?? ""
        let rateOptions = DisplayModeCatalog.refreshRates(for: currentKey, in: display.allModes)

        let tagLabel: String = {
            if display.isVirtualDisplay { return strings.virtualTag }
            return display.isBuiltIn ? strings.builtInTag : strings.externalTag
        }()
        let tagTint: Color = display.isVirtualDisplay ? .accentColor : .secondary

        return SettingsCard {
            HStack(spacing: 8) {
                Image(systemName: display.isVirtualDisplay ? "rectangle.dashed" : (display.isBuiltIn ? "laptopcomputer" : "display"))
                    .foregroundStyle(Color.accentColor)
                Text(display.name).font(.headline)
                Text(tagLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(display.isVirtualDisplay ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tagTint.opacity(0.15), in: Capsule())
                Spacer()
                if let cur = display.currentMode {
                    HStack(spacing: 6) {
                        Text(cur.shortSummary)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                        if display.currentRotation != .deg0 {
                            Text(display.currentRotation.shortLabel)
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.16), in: Capsule())
                        }
                    }
                }
            }

            Divider()

            let isKo = l10n.language == .ko
            if !display.isVirtualDisplay && !display.isBuiltIn && virtualDisplay.isSupported && !virtualDisplay.isHiDPIMirroringActive {
                let native = nativePixelSize(for: display)
                SettingsRow(
                    symbol: "rectangle.on.rectangle.angled",
                    title: strings.virtualHiDPIMirrorLabel,
                    caption: display.hasHiDPIModes
                        ? (isKo ? "가상 화면을 미러링해 원하는 비율의 2× HiDPI 스케일링을 추가로 사용할 수 있습니다." : "Mirror onto a HiDPI virtual display for extra 2× HiDPI scaling steps.")
                        : (isKo ? "이 모니터에 macOS 기본 HiDPI 모드가 없습니다. 가상 화면 미러링으로 선명한 2× HiDPI 글씨를 사용할 수 있습니다." : "macOS offers no native HiDPI modes on this monitor. Mirror onto a HiDPI virtual display for crisp 2× HiDPI text.")
                ) {
                    Button(isKo ? "HiDPI 미러링 켜기" : "Enable HiDPI Mirror") {
                        virtualDisplay.enableHiDPIMirroring(
                            for: display.displayID,
                            displayName: display.name,
                            nativePixelWidth: native.width,
                            nativePixelHeight: native.height
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(virtualDisplay.isTransitioning || native.width < VirtualDisplayCustomResolution.minWidth)
                }
                Divider()
            }

            SettingsRow(
                symbol: "rotate.right",
                title: strings.rotationLabel,
                caption: display.canRotate
                    ? (isKo ? "변경 후 15초 내 유지하지 않으면 자동으로 원래 방향으로 복원됩니다." : "Reverts automatically after 15 seconds unless confirmed.")
                    : (isKo ? "이 모니터는 macOS 화면 회전을 지원하지 않습니다." : "This display does not report rotation support in macOS.")
            ) {
                HStack(spacing: 6) {
                    DisplaySegmentedChoice(
                        selection: Binding(
                            get: { display.currentRotation },
                            set: { angle in
                                if angle != display.currentRotation {
                                    service.applyRotation(angle, to: display.displayID)
                                }
                            }
                        ),
                        options: DisplayRotationAngle.allCases.map {
                            .init(value: $0, label: $0.shortLabel)
                        },
                        accessibilityGroupLabel: strings.rotationLabel,
                        disabled: !display.canRotate
                    )
                    .frame(width: 216)

                    Button {
                        service.rotateClockwise(displayID: display.displayID)
                    } label: {
                        Image(systemName: "rotate.right")
                    }
                    .controlSize(.small)
                    .disabled(!display.canRotate)
                    .help(isKo ? "시계 방향 90° 회전" : "Rotate 90° clockwise")
                }
            }

            if display.canRotate {
                DisclosureGroup(isKo ? "이 모니터 회전 단축키 설정" : "Rotation shortcuts for this monitor") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(DisplayRotationShortcutAction.allCases) { action in
                            let bound = service.shortcut(for: display.monitorKey, action: action)
                            HStack(spacing: 10) {
                                Text(action.label(korean: isKo))
                                    .font(.callout)
                                Spacer()
                                ShortcutRecorderButton(
                                    shortcut: bound ?? GlobalShortcut.keepAwakeDefault,
                                    isEnabled: true,
                                    waitingTitle: isKo ? "단축키 입력…" : "Press keys…",
                                    requiresModifier: true,
                                    emptyTitle: bound == nil ? (isKo ? "단축키 없음" : "None") : nil,
                                    clearAction: bound != nil ? {
                                        service.setRotationShortcut(
                                            nil,
                                            monitorKey: display.monitorKey,
                                            monitorName: display.name,
                                            action: action
                                        )
                                    } : nil,
                                    invalidAction: {},
                                    captureAction: { newShortcut in
                                        service.setRotationShortcut(
                                            newShortcut,
                                            monitorKey: display.monitorKey,
                                            monitorName: display.name,
                                            action: action
                                        )
                                    }
                                )
                                .frame(width: 148)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.callout)
            }

            if !choices.isEmpty {
                let bucketKey = service.favoriteBucketKey(for: display)
                let partitioned = DisplayModeRecentFavoritesStore.partitionChoices(
                    choices,
                    recentFavorites: service.recentFavorites(for: display)
                )
                Divider()
                if !partitioned.favorites.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                            Text(isKo ? "최근 선택 즐겨찾기" : "Recent Favorites")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        let favCols = [GridItem(.adaptive(minimum: 156), spacing: 6)]
                        LazyVGrid(columns: favCols, spacing: 6) {
                            ForEach(partitioned.favorites) { mode in
                                let isSelected = mode.resolutionKey == currentKey
                                let badge = mode.isHiDPI ? strings.hiDPILabel : strings.standardLabel
                                HStack(spacing: 4) {
                                    Button {
                                        if !isSelected {
                                            service.applyMode(mode, to: display.displayID)
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: "star.fill")
                                                .font(.system(size: 9))
                                                .foregroundStyle(isSelected ? Color.accentColor : Color.orange)
                                            Text(mode.resolutionLabel)
                                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                                .lineLimit(1)
                                            Spacer(minLength: 2)
                                            Text(badge)
                                                .font(.system(size: 9, weight: .semibold))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(
                                                    (mode.isHiDPI ? Color.accentColor : Color.secondary).opacity(0.15),
                                                    in: Capsule()
                                                )
                                                .foregroundStyle(mode.isHiDPI ? Color.accentColor : Color.secondary)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        service.removeRecentFavorite(
                                            resolutionKey: mode.resolutionKey,
                                            forBucketKey: bucketKey
                                        )
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8.5, weight: .semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(isKo ? "즐겨찾기에서 제거" : "Remove from favorites")
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isSelected ? Color.accentColor.opacity(0.13) : Color.orange.opacity(0.07))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? Color.accentColor : Color.orange.opacity(0.24),
                                            lineWidth: isSelected ? 1.4 : 1
                                        )
                                )
                            }
                        }
                    }
                }
                SettingsRow(symbol: "arrow.up.left.and.arrow.down.right", title: strings.resolutionLabel) {
                    Picker(strings.resolutionLabel, selection: Binding(
                        get: {
                            choices.first(where: { $0.resolutionKey == currentKey })?.id ?? choices.first?.id ?? ""
                        },
                        set: { chosenID in
                            if let mode = choices.first(where: { $0.id == chosenID }) {
                                service.applyMode(mode, to: display.displayID)
                            }
                        }
                    )) {
                        if !partitioned.favorites.isEmpty {
                            Section(isKo ? "★ 최근 선택 (즐겨찾기)" : "★ Recent Favorites") {
                                ForEach(partitioned.favorites) { mode in
                                    let badge = mode.isHiDPI ? strings.hiDPILabel : strings.standardLabel
                                    Text("\(mode.resolutionLabel) (\(badge))").tag(mode.id)
                                }
                            }
                            if !partitioned.others.isEmpty {
                                Section(isKo ? "전체 해상도" : "All Resolutions") {
                                    ForEach(partitioned.others) { mode in
                                        let badge = mode.isHiDPI ? strings.hiDPILabel : strings.standardLabel
                                        Text("\(mode.resolutionLabel) (\(badge))").tag(mode.id)
                                    }
                                }
                            }
                        } else {
                            ForEach(choices) { mode in
                                let badge = mode.isHiDPI ? strings.hiDPILabel : strings.standardLabel
                                Text("\(mode.resolutionLabel) (\(badge))").tag(mode.id)
                            }
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: 230)
                }
            }

            if rateOptions.count > 1 {
                Divider()
                SettingsRow(symbol: "speedometer", title: strings.refreshRateLabel) {
                    HStack(spacing: 6) {
                        ForEach(rateOptions) { mode in
                            let selected = display.currentMode?.roundedHz == mode.roundedHz
                            if selected {
                                Button("\(mode.roundedHz) Hz") {}
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            } else {
                                Button("\(mode.roundedHz) Hz") {
                                    service.applyMode(mode, to: display.displayID)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }
}
