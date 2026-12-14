// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

struct DevCacheStrings {
    let tabTitle: String
    let introTitle: String
    let introCaption: String
    let scanButton: String
    let rescanButton: String
    let cancelScanButton: String
    let scanningLabel: String
    let cleaningLabel: String
    let emptyResults: String
    let allCategories: String
    let sortLabel: String
    let sortLargest: String
    let sortOldest: String
    let sortCategory: String
    let ageAll: String
    let age14Days: String
    let age30Days: String
    let age90Days: String
    let scanRootsTitle: String
    let addFolderButton: String
    let resetFoldersButton: String
    let selectSafeButton: String
    let clearSelectionButton: String
    let moveSelectedToTrashFormat: String
    let confirmTrashTitle: String
    let confirmTrashBodyFormat: String
    let confirmTrashButton: String
    let cancelButton: String
    let cautionBadge: String
    let advisoryBadge: String
    let revealInFinderHelp: String
    let daysAgoFormat: String
    let todayLabel: String
    let doneSummaryFormat: String
    let doneFailedFormat: String
    let dockerAdvisoryNote: String

    func categoryName(_ category: DevCacheCategory, uiLanguage: AppLanguage) -> String {
        let ko = uiLanguage == .ko
        switch category {
        case .xcode: return ko ? "Xcode / 시뮬레이터" : "Xcode & Simulators"
        case .nodeJS: return ko ? "Node / JS (node_modules)" : "Node & JS"
        case .pythonML: return ko ? "Python / 연구·ML (.venv)" : "Python & ML"
        case .buildTools: return ko ? "빌드 도구 (Brew·Cargo·Go)" : "Build Tools"
        case .aiModels: return ko ? "로컬 AI 모델 캐시" : "Local AI Models"
        case .docker: return "Docker"
        }
    }

    func ageFilterLabel(_ filter: DevCacheAgeFilter) -> String {
        switch filter {
        case .all: return ageAll
        case .olderThan14Days: return age14Days
        case .olderThan30Days: return age30Days
        case .olderThan90Days: return age90Days
        }
    }

    func sortOrderLabel(_ order: DevCacheSortOrder) -> String {
        switch order {
        case .largestFirst: return sortLargest
        case .oldestFirst: return sortOldest
        case .byCategory: return sortCategory
        }
    }
}

extension FeatureStrings {
    static func devCache(_ language: AppLanguage) -> DevCacheStrings {
        switch language {
        case .ko:
            return DevCacheStrings(
                tabTitle: "개발자·AI 딥 캐시",
                introTitle: "개발자·연구자용 딥 캐시 분석",
                introCaption: "Xcode DerivedData, 프로젝트별 node_modules · .venv · target · .build, pip/uv/conda, HuggingFace/Ollama 캐시와 Docker 디스크 사용량을 용량·최근 사용일순으로 분석해 휴지통으로 안전 정리합니다.",
                scanButton: "딥 캐시 스캔 시작",
                rescanButton: "다시 스캔",
                cancelScanButton: "스캔 중지",
                scanningLabel: "개발자·AI 캐시와 프로젝트 폴더를 스캔하는 중...",
                cleaningLabel: "선택한 캐시를 휴지통으로 이동하는 중...",
                emptyResults: "조건에 맞는 대용량 개발자·AI 캐시가 없습니다.",
                allCategories: "전체",
                sortLabel: "정렬",
                sortLargest: "용량 큰 순",
                sortOldest: "오래된 순",
                sortCategory: "카테고리별",
                ageAll: "전체 기간",
                age14Days: "14일 이상 미사용",
                age30Days: "30일 이상 미사용",
                age90Days: "90일 이상 미사용",
                scanRootsTitle: "프로젝트 스캔 폴더",
                addFolderButton: "폴더 추가",
                resetFoldersButton: "기본값 복원",
                selectSafeButton: "안전 캐시 선택",
                clearSelectionButton: "선택 해제",
                moveSelectedToTrashFormat: "선택 항목 휴지통으로 이동 (%@)",
                confirmTrashTitle: "선택한 개발자·AI 캐시를 휴지통으로 이동할까요?",
                confirmTrashBodyFormat: "%d개 항목(총 %@)을 macOS 휴지통으로 이동합니다. 필요하면 휴지통에서 복원하거나 프로젝트에서 다시 설치할 수 있습니다.",
                confirmTrashButton: "휴지통으로 이동",
                cancelButton: "취소",
                cautionBadge: "재다운로드 주의",
                advisoryBadge: "용량 참고용",
                revealInFinderHelp: "Finder에서 보기",
                daysAgoFormat: "%d일 전",
                todayLabel: "오늘",
                doneSummaryFormat: "%@의 캐시를 휴지통으로 이동했습니다.",
                doneFailedFormat: "%d개 항목은 이동하지 못했습니다.",
                dockerAdvisoryNote: "Docker.raw는 실행 중인 컨테이너 보호를 위해 직접 삭제하지 않습니다. Docker Desktop 또는 `docker system prune`으로 정리하세요."
            )
        default:
            return DevCacheStrings(
                tabTitle: "Dev & AI Deep Cache",
                introTitle: "Developer & Researcher Deep Cache Scanner",
                introCaption: "Inspects Xcode DerivedData, per-project node_modules, .venv, target, .build, pip/uv/conda, HuggingFace/Ollama caches, and Docker disk usage sorted by size or last-used date, then moves chosen items safely to the Trash.",
                scanButton: "Scan Deep Caches",
                rescanButton: "Rescan",
                cancelScanButton: "Stop Scan",
                scanningLabel: "Scanning developer, AI, and project artifact caches...",
                cleaningLabel: "Moving selected caches to the Trash...",
                emptyResults: "No developer or AI caches matched the current filter.",
                allCategories: "All",
                sortLabel: "Sort",
                sortLargest: "Largest first",
                sortOldest: "Oldest first",
                sortCategory: "By category",
                ageAll: "Any age",
                age14Days: "Unused 14d+",
                age30Days: "Unused 30d+",
                age90Days: "Unused 90d+",
                scanRootsTitle: "Project Scan Folders",
                addFolderButton: "Add Folder",
                resetFoldersButton: "Reset Defaults",
                selectSafeButton: "Select Safe Caches",
                clearSelectionButton: "Deselect All",
                moveSelectedToTrashFormat: "Move Selected to Trash (%@)",
                confirmTrashTitle: "Move selected developer & AI caches to Trash?",
                confirmTrashBodyFormat: "Moves %d items (%@) to the macOS Trash. You can restore them from the Trash or reinstall project dependencies anytime.",
                confirmTrashButton: "Move to Trash",
                cancelButton: "Cancel",
                cautionBadge: "Large Redownload",
                advisoryBadge: "Advisory Only",
                revealInFinderHelp: "Reveal in Finder",
                daysAgoFormat: "%dd ago",
                todayLabel: "Today",
                doneSummaryFormat: "Moved %@ of caches to the Trash.",
                doneFailedFormat: "%d items could not be moved.",
                dockerAdvisoryNote: "Docker.raw is shown for visibility only and never trashed directly. Reclaim space via Docker Desktop or `docker system prune`."
            )
        }
    }
}
