import Foundation

// 수집기(collector/)가 trend-data 브랜치에 쓰는 JSON과 1:1로 대응하는 모델.
// 스키마를 바꾸면 collector/trendcollector/aggregate.py 와 함께 고친다.

enum PeriodType: String, Codable, CaseIterable, Identifiable, Sendable {
    case daily, weekly, monthly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: "일간"
        case .weekly: "주간"
        case .monthly: "월간"
        }
    }

    /// 순위 변동 비교 대상
    var previousLabel: String {
        switch self {
        case .daily: "전일"
        case .weekly: "전주"
        case .monthly: "전월"
        }
    }
}

// MARK: - index.json

struct TrendIndex: Codable, Sendable {
    let schemaVersion: Int
    let generatedAt: Date
    let regions: [RegionInfo]
    let sources: [SourceInfo]

    func region(_ code: String) -> RegionInfo? { regions.first { $0.code == code } }
    func source(_ id: String) -> SourceInfo? { sources.first { $0.id == id } }
}

struct RegionInfo: Codable, Identifiable, Hashable, Sendable {
    let code: String
    let name: String
    let timezone: String
    let daily: [String]
    let weekly: [String]
    let monthly: [String]

    var id: String { code }

    /// 최신순 키 목록
    func keys(for period: PeriodType) -> [String] {
        switch period {
        case .daily: daily
        case .weekly: weekly
        case .monthly: monthly
        }
    }

    var flag: String {
        let scalars = code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127_397 + $0.value) }
        return String(String.UnicodeScalarView(scalars))
    }
}

struct SourceInfo: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let shortName: String
    let symbol: String
    let homepage: String
    let description: String
    let method: String
    let metricName: String
    let weight: Double
    let inCombined: Bool
}

// MARK: - {REGION}/{period}/{key}.json

struct PeriodReport: Codable, Sendable {
    let schemaVersion: Int
    let region: String
    let period: PeriodType
    let key: String
    let start: String
    let end: String
    let isPartial: Bool
    let generatedAt: Date
    let days: [String]
    /// 아직 확정되지 않은 날 (오늘, 위키백과 집계 대기 등)
    let partialDays: [String]?
    let hasPrevious: Bool?
    let sources: [SourceReport]
    let combined: [CombinedItem]

    var comparesWithPrevious: Bool { hasPrevious ?? false }

    /// 추이 차트용: 확정된 날의 (날짜, series 인덱스)
    var settledDayIndices: [(day: String, index: Int)] {
        let partial = Set(partialDays ?? [])
        return days.enumerated().compactMap { partial.contains($1) ? nil : ($1, $0) }
    }

    func source(_ id: String) -> SourceReport? { sources.first { $0.id == id } }

    func combinedItem(_ key: String) -> CombinedItem? { combined.first { $0.key == key } }

    /// 같은 키워드(match 키)를 가진 출처별 항목
    func sourceItems(matching key: String) -> [(source: SourceReport, item: SourceItem)] {
        sources.compactMap { src in
            src.items.first { $0.match == key }.map { (src, $0) }
        }
    }

    var hasAnyData: Bool { !combined.isEmpty || sources.contains { !$0.items.isEmpty } }
}

enum SourceStatus: String, Sendable {
    case ok, pending, error, missing
}

struct SourceReport: Codable, Identifiable, Sendable {
    let id: String
    let status: String
    let message: String?
    let note: String?
    let updatedAt: Date?
    let items: [SourceItem]

    var state: SourceStatus { SourceStatus(rawValue: status) ?? .missing }
}

struct SourceItem: Codable, Identifiable, Hashable, Sendable {
    let key: String
    let match: String?
    let keyword: String
    let subtitle: String?
    let rank: Int
    let score: Double
    let metric: Int?
    let metricText: String?
    let url: String?
    let image: String?
    let news: [NewsLink]?
    /// 기간 집계에서 등장한 일수
    let days: Int?
    /// 일간: 하루 동안 피드에 등장한 횟수(시간 단위 조회 기준)
    let appearances: Int?
    let firstSeen: Date?

    var id: String { key }
    var link: URL? { url.flatMap(URL.init(string:)) }
    var imageURL: URL? { image.flatMap(URL.init(string:)) }
}

struct NewsLink: Codable, Hashable, Identifiable, Sendable {
    let title: String
    let url: String
    let source: String?
    let image: String?

    var id: String { url }
    var link: URL? { URL(string: url) }
}

struct CombinedItem: Codable, Identifiable, Hashable, Sendable {
    let key: String
    let keyword: String
    let rank: Int
    let score: Double
    let prevRank: Int?
    let days: Int
    let image: String?
    let sources: [SourceHit]
    /// 주간/월간: report.days 와 같은 순서의 일별 종합 점수
    let series: [Double]?

    var id: String { key }
    var imageURL: URL? { image.flatMap(URL.init(string:)) }

    func change(comparable: Bool) -> RankChange {
        guard comparable else { return .unknown }
        guard let prevRank else { return .new }
        if prevRank > rank { return .up(prevRank - rank) }
        if prevRank < rank { return .down(rank - prevRank) }
        return .same
    }
}

struct SourceHit: Codable, Hashable, Sendable {
    let id: String
    let rank: Int?
    let score: Double
    /// 종합 점수에 기여한 몫. 모든 출처의 contribution 합 = 종합 점수
    let contribution: Double
}

enum RankChange: Equatable, Sendable {
    case new, up(Int), down(Int), same, unknown
}
