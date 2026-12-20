// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

/// Settings card for the Tailscale Extended Secondary Monitor:
/// turns any Tailscale-connected iPad, iPhone, MacBook, Windows PC, or Android device
/// into a real macOS extended monitor with zero client app install (browser/PWA + QR code).
struct TailscaleDisplayCardView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = TailscaleDisplayService.shared

    let strings: DisplayModeStrings

    private var isKo: Bool { l10n.language == .ko }

    var body: some View {
        SettingsCard(title: strings.tailscaleDisplaySectionTitle) {
            VStack(alignment: .leading, spacing: 12) {
                headerBar

                if !service.hasScreenRecordingPermission {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(isKo
                             ? "확장 화면을 전송하려면 macOS 화면 기록(Screen Recording) 권한이 필요합니다."
                             : "Screen Recording permission is required to stream the extended display.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(isKo ? "권한 요청" : "Grant Access") {
                            service.requestScreenRecordingPermission()
                        }
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                if let err = service.lastError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let note = service.statusNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if service.isRunning {
                    activeSessionPanel
                }

                Divider()

                SettingsRow(
                    symbol: "cable.connector",
                    title: strings.tailscaleDisplayConnectionModeLabel,
                    caption: connectionModeCaption
                ) {
                    Picker("", selection: Binding(
                        get: { service.connectionMode },
                        set: { service.setConnectionMode($0) }
                    )) {
                        ForEach(TailscaleDisplayConnectionMode.allCases) { mode in
                            Text(mode.label(korean: isKo)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 230)
                }

                if service.connectionMode == .localWiFi {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lock.open.trianglebadge.exclamationmark")
                            .foregroundStyle(.orange)
                        Text(isKo
                             ? "같은 Wi-Fi 모드는 별도 인증서 설치 없는 브라우저 호환을 위해 로컬 HTTP/WebSocket을 사용합니다. 신뢰할 수 있는 집·사무실 Wi-Fi에서만 사용하고, 공용 Wi-Fi에서는 암호화된 Tailscale 전용 또는 USB 직결 모드를 권장합니다."
                             : "Same Wi-Fi uses local HTTP/WebSocket for zero-install browser compatibility. Use only on trusted home/office Wi-Fi; prefer encrypted Tailscale or USB Direct on public networks.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                SettingsRow(
                    symbol: "rectangle.on.rectangle",
                    title: strings.tailscaleDisplayModeLabel,
                    caption: isKo
                        ? "확장 화면은 창을 태블릿으로 끌어 옮길 수 있고, 주 화면 복제는 현재 맥 화면을 그대로 보여줍니다."
                        : "Extend lets you drag windows onto your tablet; Mirror duplicates your main Mac display."
                ) {
                    HStack(spacing: 4) {
                        ForEach(TailscaleDisplayMode.allCases) { mode in
                            let selected = service.displayMode == mode
                            Button {
                                service.setDisplayMode(mode)
                            } label: {
                                Text(mode.label(korean: isKo))
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Color.white : Color.primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(selected ? Color.accentColor : Color.secondary.opacity(0.10))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if service.displayMode == .extend {
                    SettingsRow(
                        symbol: "ipad.landscape",
                        title: strings.tailscaleDisplayPresetLabel,
                        caption: isKo
                            ? "Android 16:10 태블릿, iPad, iPhone, PC 비율에 맞는 해상도를 선택하세요. 연결 후 화면 맞춤도 가능합니다."
                            : "Pick a resolution tailored to your Android 16:10 tablet, iPad, iPhone, Mac, or Windows display."
                    ) {
                        Picker("", selection: Binding(
                            get: { service.selectedPreset },
                            set: { service.setPreset($0) }
                        )) {
                            ForEach(TailscaleDisplayPreset.allCases) { preset in
                                Text(preset.label(korean: isKo)).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 245)
                    }

                    SettingsRow(
                        symbol: "rectangle.portrait.rotate",
                        title: strings.tailscaleDisplayOrientationLabel,
                        caption: isKo
                            ? "논문·PDF·코드 읽기용 세로 화면 또는 기본 가로 화면을 즉시 전환합니다."
                            : "Switch between Landscape and Portrait (great for vertical reading on tablets)."
                    ) {
                        HStack(spacing: 4) {
                            ForEach(TailscaleDisplayOrientation.allCases) { orient in
                                let selected = service.orientation == orient
                                Button {
                                    service.setOrientation(orient)
                                } label: {
                                    Text(orient.label(korean: isKo))
                                        .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? Color.white : Color.primary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 4)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(selected ? Color.accentColor : Color.secondary.opacity(0.10))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    SettingsRow(
                        symbol: "rectangle.split.2x1",
                        title: strings.tailscaleDisplayPlacementLabel,
                        caption: isKo
                            ? "현재 메인 화면 기준으로 보조 모니터를 배치할 방향입니다. 마우스가 해당 모서리로 넘어갑니다."
                            : "Choose which side of your primary screen the extended monitor attaches to."
                    ) {
                        HStack(spacing: 4) {
                            ForEach(TailscaleDisplayPlacement.allCases) { pos in
                                let selected = service.placement == pos
                                Button {
                                    service.setPlacement(pos)
                                } label: {
                                    Text(pos.label(korean: isKo))
                                        .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? Color.white : Color.primary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(selected ? Color.accentColor : Color.secondary.opacity(0.10))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                SettingsRow(
                    symbol: "waveform.path.ecg",
                    title: strings.tailscaleDisplayQualityLabel,
                    caption: isKo
                        ? "USB 직결·로컬 Wi-Fi에서는 선명/60fps, 저발열이나 외부 릴레이 환경에서는 절약을 권장합니다."
                        : "Use Sharp/60fps on USB or local Wi-Fi, or Low Bandwidth for cooler thermals and relays."
                ) {
                    Picker("", selection: Binding(
                        get: { service.quality },
                        set: { service.setQuality($0) }
                    )) {
                        ForEach(TailscaleDisplayQuality.allCases) { q in
                            Text(q.label(korean: isKo)).tag(q)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }

                SettingsRow(
                    symbol: "hand.tap",
                    title: strings.tailscaleDisplayRemoteInputLabel,
                    caption: isKo
                        ? "기본값 꺼짐(보기 전용). 켜면 태블릿 터치·S펜·애플펜슬·마우스로 이 화면을 직접 조작할 수 있습니다."
                        : "Off by default (view-only). When enabled, touch, stylus, and mouse input are clamped to this display."
                ) {
                    Toggle("", isOn: Binding(
                        get: { service.allowRemoteInput },
                        set: { service.setAllowRemoteInput($0) }
                    ))
                    .labelsHidden()
                }

                if service.connectionMode == .usbAndroid || !service.usbDevices.isEmpty {
                    Divider()
                    androidUSBPanel
                }
            }
        }
        .onAppear {
            service.refreshEnvironment()
        }
    }

    private var connectionModeCaption: String {
        switch service.connectionMode {
        case .tailscaleOnly:
            return isKo
                ? "Tailscale 가상 사설망(100.x) 전용으로 안전하게 바인딩합니다. 외부에서도 연결 가능합니다."
                : "Binds strictly to your Tailscale interface (100.64.0.0/10) for remote and LAN devices."
        case .localWiFi:
            return isKo
                ? "같은 Wi-Fi에 연결된 Android 태블릿·iPad·PC에서 Tailscale 없이 QR 스캔만으로 연결합니다."
                : "Connect any Android tablet, iPad, or PC on the same Wi-Fi via QR without Tailscale."
        case .usbAndroid:
            return isKo
                ? "USB 데이터 케이블(ADB)로 지연 없이 직결합니다. Wi-Fi나 별도 Android 앱 설치가 필요 없습니다."
                : "Direct zero-Wi-Fi USB cable link via ADB reverse. No Android APK installation needed."
        }
    }

    private var androidUSBPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "candybarphone")
                    .foregroundStyle(Color.accentColor)
                Text(isKo ? "Android 태블릿 USB 직결 (ADB)" : "Android Tablet USB Direct (ADB)")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button(isKo ? "기기 새로고침" : "Refresh USB") {
                    service.refreshUSBDevices()
                }
                .controlSize(.small)
            }

            if service.adbPath == nil {
                Text(isKo
                     ? "USB 직결을 쓰려면 `brew install android-platform-tools`로 adb를 설치해 주세요. (같은 Wi-Fi 모드는 adb 없이 바로 사용 가능)"
                     : "Install adb via `brew install android-platform-tools` for USB Direct mode (Same Wi-Fi works without adb).")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if service.usbDevices.isEmpty {
                Text(isKo
                     ? "연결된 Android 기기가 없습니다. 태블릿 개발자 옵션에서 USB 디버깅을 켜고 데이터 케이블로 연결해 주세요."
                     : "No Android USB devices detected. Enable USB Debugging in Developer Options and plug in a data cable.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(service.usbDevices) { dev in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(dev.isAuthorized ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(dev.displayName)
                                .font(.caption.weight(.semibold))
                            Text(dev.isUnauthorized
                                 ? (isKo ? "태블릿 화면에서 [USB 디버깅 허용]을 눌러 주세요 (\(dev.serial))" : "Accept USB Debugging prompt on tablet (\(dev.serial))")
                                 : "\(dev.serial) · \(dev.state)")
                                .font(.caption2)
                                .foregroundStyle(dev.isUnauthorized ? .orange : .secondary)
                        }
                        Spacer()
                        if dev.isAuthorized {
                            if service.isRunning {
                                Button(service.isOpeningUSBViewer
                                       ? (isKo ? "여는 중…" : "Opening…")
                                       : (isKo ? "태블릿에서 바로 열기" : "Open on Tablet")) {
                                    service.setUSBTargetSerial(dev.serial)
                                    service.openOnUSBTablet(serial: dev.serial)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(service.isOpeningUSBViewer)
                            } else {
                                Button(isKo ? "USB 직결 시작" : "Start USB") {
                                    service.setUSBTargetSerial(dev.serial)
                                    service.setConnectionMode(.usbAndroid)
                                    service.start()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(7)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                }
            }

            SettingsRow(
                symbol: "bolt.horizontal.circle",
                title: strings.tailscaleDisplayUSBAutoConnectLabel,
                caption: isKo
                    ? "승인된 Android 태블릿을 USB로 꽂으면 자동으로 USB 보조 모니터를 켜고 태블릿 브라우저를 엽니다."
                    : "Automatically starts USB secondary display and launches the viewer when your Android tablet plugs in."
            ) {
                Toggle("", isOn: Binding(
                    get: { service.usbAutoConnectEnabled },
                    set: { service.setUSBAutoConnect($0) }
                ))
                .labelsHidden()
            }
        }
    }

    private var headerBar: some View {
        let transportReady: Bool = {
            switch service.connectionMode {
            case .tailscaleOnly: return service.tailscaleIPv4 != nil
            case .localWiFi: return service.localLANIPv4 != nil
            case .usbAndroid: return service.adbPath != nil
            }
        }()
        return HStack(spacing: 10) {
            Circle()
                .fill(service.isRunning ? Color.green : (transportReady ? Color.secondary.opacity(0.45) : Color.orange))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(service.isRunning
                         ? (isKo
                            ? "\(service.displayMode == .mirror ? "화면 복제" : "보조 모니터") 활성화됨 (\(service.activeWidth)×\(service.activeHeight))"
                            : "\(service.displayMode == .mirror ? "Mirror" : "Secondary Monitor") Active (\(service.activeWidth)×\(service.activeHeight))")
                         : (isKo ? "태블릿 · 다른 기기를 USB/무선 보조 모니터로 연결" : "Use Android tablet, iPad, or PC as USB/Wi-Fi monitor"))
                        .font(.callout.weight(.semibold))
                    if let client = service.connectedClientInfo {
                        Text("\(client) · \(service.liveFPS)fps")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.12), in: Capsule())
                    }
                }

                Text(transportSubtitle)
                    .font(.caption)
                    .foregroundStyle(transportReady ? Color.secondary : Color.orange)
            }

            Spacer()

            if service.isRunning {
                Button(isKo ? "중지" : "Stop") {
                    service.stop()
                }
                .controlSize(.regular)
            } else {
                Button(service.isStarting ? (isKo ? "시작 중…" : "Starting…") : (isKo ? "보조 모니터 시작" : "Start Monitor")) {
                    service.start()
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.isStarting || (!service.isSupported && service.displayMode == .extend))
            }
        }
    }

    private var transportSubtitle: String {
        switch service.connectionMode {
        case .tailscaleOnly:
            if let ip = service.tailscaleIPv4 {
                return isKo
                    ? "Tailscale 전용 (\(ip)) · 별도 앱 설치 없이 브라우저로 즉시 연결"
                    : "Tailscale Only (\(ip)) · Zero client app install (browser/PWA)"
            }
            return isKo
                ? "Tailscale(100.x) 미감지 · 같은 Wi-Fi 또는 USB 직결 모드로 변경해 바로 쓸 수 있습니다."
                : "Tailscale not detected · Switch to Same Wi-Fi or USB Direct to connect immediately."
        case .localWiFi:
            if let ip = service.localLANIPv4 {
                return isKo
                    ? "같은 Wi-Fi LAN (\(ip)) · Android 태블릿·iPad 브라우저에서 QR 스캔으로 즉시 연결"
                    : "Local Wi-Fi LAN (\(ip)) · Scan QR from any Android tablet or iPad browser"
            }
            return isKo
                ? "활성 Wi-Fi / 이더넷 사설 IP가 감지되지 않았습니다."
                : "No active local Wi-Fi / Ethernet private IPv4 detected."
        case .usbAndroid:
            let authCount = service.usbDevices.filter(\.isAuthorized).count
            if authCount > 0 {
                return isKo
                    ? "USB 직결 준비됨 (승인된 Android 기기 \(authCount)대) · Wi-Fi·앱 설치 불필요"
                    : "USB Direct ready (\(authCount) authorized Android device) · Zero Wi-Fi or APK needed"
            }
            return isKo
                ? "USB 직결 (127.0.0.1 + ADB) · Android 태블릿을 케이블로 연결해 주세요."
                : "USB Direct (127.0.0.1 + ADB) · Connect your Android tablet with a USB data cable."
        }
    }

    private var activeSessionPanel: some View {
        HStack(alignment: .center, spacing: 14) {
            if let qr = service.qrCodeImage {
                Image(nsImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 124, height: 124)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(isKo
                     ? "1. iPad·iPhone 카메라로 QR 스캔 (또는 다른 Mac·Windows 브라우저에서 아래 주소 열기)"
                     : "1. Scan QR with iPad/iPhone camera, or open the URL below on any Tailscale Mac/Windows browser")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let url = service.connectionURL {
                    Text(url)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)
                }

                HStack(spacing: 8) {
                    Button(isKo ? "연결 주소 복사" : "Copy URL") {
                        service.copyConnectionURL()
                    }
                    .controlSize(.small)

                    if service.connectionMode == .usbAndroid && service.usbDevices.contains(where: \.isAuthorized) {
                        Button(isKo ? "태블릿에서 바로 열기 (USB)" : "Open on Tablet (USB)") {
                            service.openOnUSBTablet()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(service.isOpeningUSBViewer)
                    }

                    if service.displayMode == .extend, let vp = service.clientViewportSize {
                        Button(isKo
                               ? "기기 화면에 맞추기 (\(Int(vp.width))×\(Int(vp.height)))"
                               : "Auto-Fit Client (\(Int(vp.width))×\(Int(vp.height)))") {
                            service.applyClientAutoFit()
                        }
                        .controlSize(.small)
                    }
                }

                Text(isKo
                     ? "팁: iPad/iPhone Safari에서 ‘공유 → 홈 화면에 추가’하면 주소창 없는 진짜 풀스크린 보조 모니터로 쓸 수 있습니다."
                     : "Tip: On iPad/iPhone Safari, use Share → Add to Home Screen for true distraction-free fullscreen.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
}
