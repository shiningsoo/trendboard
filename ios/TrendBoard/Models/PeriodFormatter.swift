import Foundation

/// 기간 키("2026-12-12", "2026-W50", "2026-12")를 날짜·표시 문자열로 바꾼다.
/// 키는 지역 시간대의 '달력 날짜'이므로 계산은 모두 UTC 달력으로 한다.
enum PeriodFormatter {
    private static let utc = TimeZone(identifier: "UTC")!
    private static let locale = Locale(identifier: "ko_KR")

    private static let gregorian: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = utc
        c.locale = locale
        return c
    }()

    private static let iso: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = utc
        return c
    }()

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = gregorian
        f.timeZone = utc
        f.locale = locale
        f.dateFormat = format
        return f
    }

    private static let dayParser = formatter("yyyy-MM-dd")
    private static let dayTitle = formatter("M월 d일 (E)")
    private static let dayTitleWithYear = formatter("yyyy년 M월 d일 (E)")
    private static let shortDay = formatter("M.d")

    static func date(fromDay key: String) -> Date? { dayParser.date(from: key) }

    static func dayKey(_ date: Date) -> String { dayParser.string(from: date) }

    /// 기간의 시작일
    static func startDate(of key: String, period: PeriodType) -> Date? {
        switch period {
        case .daily:
            return date(fromDay: key)
        case .weekly:
            let parts = key.split(separator: "-W")
            guard parts.count == 2, let y = Int(parts[0]), let w = Int(parts[1]) else { return nil }
            return iso.date(from: DateComponents(weekday: 2, weekOfYear: w, yearForWeekOfYear: y))
        case .monthly:
            return date(fromDay: key + "-01")
        }
    }

    /// 날짜가 속한 기간 키
    static func key(containing date: Date, period: PeriodType) -> String {
        switch period {
        case .daily:
            return dayKey(date)
        case .weekly:
            let c = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return String(format: "%04d-W%02d", c.yearForWeekOfYear ?? 0, c.weekOfYear ?? 0)
        case .monthly:
            let c = gregorian.dateComponents([.year, .month], from: date)
            return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
        }
    }

    static func title(for key: String, period: PeriodType) -> String {
        guard let start = startDate(of: key, period: period) else { return key }
        switch period {
        case .daily:
            let sameYear = gregorian.component(.year, from: start) == gregorian.component(.year, from: .now)
            return (sameYear ? dayTitle : dayTitleWithYear).string(from: start)
        case .weekly:
            let end = gregorian.date(byAdding: .day, value: 6, to: start) ?? start
            return "\(shortDay.string(from: start)) – \(shortDay.string(from: end))"
        case .monthly:
            let c = gregorian.dateComponents([.year, .month], from: start)
            return "\(c.year ?? 0)년 \(c.month ?? 0)월"
        }
    }

    static func subtitle(for key: String, period: PeriodType) -> String {
        guard startDate(of: key, period: period) != nil else { return "" }
        switch period {
        case .daily:
            return "일간 인기 키워드"
        case .weekly:
            // ISO 주 연도는 키에서 읽는다 (예: 2026-W01은 2025년 12월 29일에 시작)
            let parts = key.split(separator: "-W").map(String.init)
            return "\(parts.first ?? "")년 \(Int(parts.last ?? "") ?? 0)주차 (월–일)"
        case .monthly:
            return "월간 인기 키워드"
        }
    }

    static func shortDayLabel(_ dayKey: String) -> String {
        date(fromDay: dayKey).map(shortDay.string(from:)) ?? dayKey
    }

    static func relative(_ date: Date, now: Date = .now) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = locale
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: now)
    }

    static func timestamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.dateFormat = "M월 d일 a h:mm"
        return f.string(from: date)
    }
}
