import Foundation
import Observation

/// 대시보드 화면 상태: 색인 → (지역·기간·날짜 선택) → 기간 리포트
@MainActor
@Observable
final class DashboardModel {
    enum Phase: Equatable {
        case idle, loading, loaded, failed(String)
    }

    private(set) var index: TrendIndex?
    private(set) var report: PeriodReport?
    private(set) var phase: Phase = .idle
    private(set) var isLoadingReport = false
    private(set) var reportError: String?
    /// 네트워크 대신 기기에 저장된 데이터를 보여주는 중
    private(set) var isShowingCachedData = false

    private(set) var period: PeriodType
    private(set) var regionCode: String
    private(set) var selectedKey: String?

    private var repository: TrendRepository?
    private var configError: String?
    private var followsLatest = true
    private var reportRequestID = 0
    private var memoryCache: [String: PeriodReport] = [:]

    init(baseURLString: String = AppConfig.storedDataURL) {
        let defaults = UserDefaults.standard
        period = defaults.string(forKey: AppConfig.periodKey).flatMap(PeriodType.init(rawValue:)) ?? .daily
        regionCode = defaults.string(forKey: AppConfig.regionKey) ?? "KR"
        configure(baseURLString)
    }

    // MARK: - 조회 상태

    var region: RegionInfo? { index?.region(regionCode) }

    /// 현재 지역·기간에서 고를 수 있는 키 (최신순)
    var availableKeys: [String] { region?.keys(for: period) ?? [] }

    var canGoOlder: Bool { position.map { $0 < availableKeys.count - 1 } ?? false }
    var canGoNewer: Bool { position.map { $0 > 0 } ?? false }

    private var position: Int? { selectedKey.flatMap { availableKeys.firstIndex(of: $0) } }

    var sourcesInCombined: [SourceInfo] { index?.sources.filter(\.inCombined) ?? [] }

    func sourceInfo(_ id: String) -> SourceInfo? { index?.source(id) }

    func sourceName(_ id: String) -> String { sourceInfo(id)?.shortName ?? id }

    // MARK: - 동작

    func updateBaseURL(_ value: String) async {
        configure(value)
        index = nil
        report = nil
        memoryCache = [:]
        phase = .idle
        await refresh()
    }

    func refresh() async {
        guard let repository else {
            phase = .failed(configError ?? "데이터 저장소 주소를 확인해 주세요.")
            return
        }
        if index == nil { phase = .loading }
        do {
            let result = try await repository.index()
            index = result.value
            isShowingCachedData = result.fromCache
            phase = .loaded
            normalizeSelection()
            await loadReport(force: true)
        } catch {
            if index == nil {
                phase = .failed(error.localizedDescription)
            } else {
                reportError = error.localizedDescription
            }
        }
    }

    func setPeriod(_ newValue: PeriodType) async {
        guard newValue != period else { return }
        let reference = selectedKey.flatMap { PeriodFormatter.startDate(of: $0, period: period) }
        period = newValue
        UserDefaults.standard.set(newValue.rawValue, forKey: AppConfig.periodKey)
        let keys = availableKeys
        if !followsLatest, let reference, case let key = PeriodFormatter.key(containing: reference, period: newValue),
           keys.contains(key) {
            selectedKey = key
        } else {
            selectedKey = keys.first
            followsLatest = true
        }
        await loadReport()
    }

    func setRegion(_ code: String) async {
        guard code != regionCode else { return }
        regionCode = code
        UserDefaults.standard.set(code, forKey: AppConfig.regionKey)
        normalizeSelection()
        await loadReport()
    }

    func select(_ key: String) async {
        guard key != selectedKey else { return }
        selectedKey = key
        followsLatest = key == availableKeys.first
        await loadReport()
    }

    func goOlder() async {
        guard let i = position, i + 1 < availableKeys.count else { return }
        await select(availableKeys[i + 1])
    }

    func goNewer() async {
        guard let i = position, i > 0 else { return }
        await select(availableKeys[i - 1])
    }

    // MARK: - 내부

    private func configure(_ value: String) {
        do {
            repository = try TrendRepository(baseURLString: value)
            configError = nil
        } catch {
            repository = nil
            configError = error.localizedDescription
        }
    }

    private func normalizeSelection() {
        guard let index else { return }
        if index.region(regionCode) == nil, let first = index.regions.first {
            regionCode = first.code
        }
        let keys = availableKeys
        if followsLatest || selectedKey.map({ !keys.contains($0) }) ?? true {
            selectedKey = keys.first
            followsLatest = true
        }
    }

    private func cacheKey(_ key: String) -> String { "\(regionCode)/\(period.rawValue)/\(key)" }

    private func loadReport(force: Bool = false) async {
        guard let repository, let key = selectedKey else {
            report = nil
            return
        }
        reportRequestID += 1
        let requestID = reportRequestID
        let cacheKey = cacheKey(key)
        let cached = memoryCache[cacheKey]
        report = cached
        reportError = nil
        // 확정된(지난) 기간은 한 번 받은 것을 그대로 쓴다.
        if let cached, !cached.isPartial, !force { return }

        isLoadingReport = true
        defer { if requestID == reportRequestID { isLoadingReport = false } }
        do {
            let result = try await repository.report(region: regionCode, period: period, key: key)
            guard requestID == reportRequestID else { return }
            report = result.value
            memoryCache[cacheKey] = result.value
            if result.fromCache { isShowingCachedData = true }
        } catch {
            guard requestID == reportRequestID else { return }
            reportError = error.localizedDescription
        }
    }
}
