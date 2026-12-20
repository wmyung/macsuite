// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct WiFiOptimizerStrings {
    let pageTitle: String
    let subtitle: String
    let hubDescription: String

    let statusSection: String
    let guardSection: String
    let dnsSection: String
    let scannerSection: String

    let enableGuardToggle: String
    let enableGuardCaption: String
    let autoRoamToggle: String
    let autoRoamCaption: String
    let roamThresholdLabel: String
    let minImprovementLabel: String
    let preferHigherBandToggle: String
    let captiveHelperToggle: String
    let captiveHelperCaption: String
    let autoHealToggle: String
    let autoHealCaption: String

    let refreshButton: String
    let optimizeNowButton: String
    let openCaptivePortalButton: String
    let flushDNSButton: String
    let benchmarkDNSButton: String
    let scanNetworksButton: String
    let privacyNote: String
    let commandOptimizeWiFi: String
}

extension FeatureStrings {
    static func wifiOptimizer(_ language: AppLanguage) -> WiFiOptimizerStrings {
        switch language {
        case .ko:
            return WiFiOptimizerStrings(
                pageTitle: "Wi-Fi 연결 최적화",
                subtitle: "집·병원·카페·호텔 등 어떤 환경에서도 Wi-Fi 신호 품질·채널 혼잡도·캡티브 포털을 실시간 진단하고, 약신호 자동 로밍·최적 DNS 전환·원클릭 연결 복구로 안정적인 접속을 유지합니다.",
                hubDescription: "실시간 Wi-Fi 신호·채널 혼잡도 분석, 약신호 시 더 강한 AP 자동 전환, 공용 Wi-Fi 로그인(캡티브 포털) 보조, 최적 DNS 벤치마크·원클릭 연결 복구",
                statusSection: "현재 Wi-Fi 상태 · 실시간 진단",
                guardSection: "자동 연결 최적화 가드",
                dnsSection: "DNS 속도 측정 · 원클릭 전환",
                scannerSection: "주변 Wi-Fi · 채널 혼잡도 스캔",
                enableGuardToggle: "백그라운드 Wi-Fi 자동 최적화 켜기",
                enableGuardCaption: "끄면 백그라운드 주기 점검을 완전히 중지하며, 수동 진단·최적화 버튼만 사용할 수 있습니다.",
                autoRoamToggle: "약신호 시 더 강한 AP 자동 로밍",
                autoRoamCaption: "신호가 기준치 이하로 연속 저하되면 같은 이름(메시/기관 Wi-Fi)의 더 강한 AP나 알려진 더 강한 네트워크로 자동 전환합니다.",
                roamThresholdLabel: "자동 로밍 시작 기준 신호",
                minImprovementLabel: "최소 개선 폭 (잦은 전환 방지)",
                preferHigherBandToggle: "5 GHz / 6 GHz 고속 대역 우선 선택",
                captiveHelperToggle: "공용 Wi-Fi 로그인(캡티브 포털) 자동 감지",
                captiveHelperCaption: "호텔·카페·공항 등에서 로그인 페이지가 가로채는 상황을 감지해 로그인 창 열기와 DHCP DNS 임시 복원을 안내합니다.",
                autoHealToggle: "연결 먹통 시 자동 복구 (DNS 캐시 초기화 · 재연결)",
                autoHealCaption: "Wi-Fi는 연결돼 있는데 인터넷 응답이 연속 실패하면 10분 쿨다운으로 자동 복구를 시도합니다.",
                refreshButton: "새로고침",
                optimizeNowButton: "지금 최적화 · 연결 복구",
                openCaptivePortalButton: "로그인 페이지 열기",
                flushDNSButton: "DNS 캐시 비우기",
                benchmarkDNSButton: "DNS 속도 측정",
                scanNetworksButton: "주변 Wi-Fi 스캔",
                privacyNote: "Apple 공식 CoreWLAN·networksetup·dscacheutil만 사용하며 커널 확장이나 AirDrop/Tailscale을 방해하는 강제 차단을 사용하지 않습니다. Wi-Fi 이름(SSID) 표시와 주변 스캔에는 macOS 위치 서비스 권한이 필요합니다.",
                commandOptimizeWiFi: "Wi-Fi 연결 지금 최적화"
            )
        default:
            return WiFiOptimizerStrings(
                pageTitle: "Wi-Fi Optimizer",
                subtitle: "Monitors live signal quality, channel congestion, and captive portals in any environment, with weak-signal AP auto-roaming, fast DNS benchmarking, and 1-click link recovery.",
                hubDescription: "Live CoreWLAN signal and channel diagnostics, weak-signal auto-roaming, captive portal helper, DNS latency benchmark, and 1-click Wi-Fi link recovery.",
                statusSection: "Live Wi-Fi Status & Diagnostics",
                guardSection: "Automatic Connection Guard",
                dnsSection: "DNS Benchmark & 1-Click Switch",
                scannerSection: "Nearby Networks & Channel Congestion",
                enableGuardToggle: "Enable Background Wi-Fi Guard",
                enableGuardCaption: "When off, zero background polling runs; manual diagnostics and 1-click optimize remain available.",
                autoRoamToggle: "Auto-Roam to Stronger AP on Weak Signal",
                autoRoamCaption: "Automatically switches to a demonstrably stronger BSSID on the same SSID (mesh/enterprise) or stronger known network when signal stays weak.",
                roamThresholdLabel: "Auto-Roam Signal Threshold",
                minImprovementLabel: "Minimum Gain (Anti-Flap Hysteresis)",
                preferHigherBandToggle: "Prefer 5 GHz / 6 GHz Bands",
                captiveHelperToggle: "Detect Captive Portals Automatically",
                captiveHelperCaption: "Detects hotel, cafe, and airport login pages and offers 1-click portal open plus DHCP DNS restore.",
                autoHealToggle: "Auto-Heal Stalled Links (Flush DNS & Reconnect)",
                autoHealCaption: "Automatically flushes DNS cache and refreshes the link with a 10-minute cooldown if internet stalls repeatedly while associated.",
                refreshButton: "Refresh",
                optimizeNowButton: "Optimize & Heal Now",
                openCaptivePortalButton: "Open Login Portal",
                flushDNSButton: "Flush DNS Cache",
                benchmarkDNSButton: "Benchmark DNS",
                scanNetworksButton: "Scan Nearby Wi-Fi",
                privacyNote: "Uses native Apple CoreWLAN, networksetup, and dscacheutil with zero kernel extensions and without breaking AirDrop or Tailscale. macOS requires Location Services permission to reveal Wi-Fi SSIDs and BSSIDs.",
                commandOptimizeWiFi: "Optimize Wi-Fi Connection Now"
            )
        }
    }
}
