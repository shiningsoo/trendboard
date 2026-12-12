import SwiftUI

extension Color {
    static let groupedBackground = Color(uiColor: .systemGroupedBackground)
    static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
    static let subtleFill = Color(uiColor: .tertiarySystemFill)

    /// 한국식 증감 색: 상승 빨강, 하락 파랑
    static let rankUp = Color.red
    static let rankDown = Color.blue
}

/// 출처별 고유 색·아이콘
enum SourceStyle {
    static func color(_ id: String) -> Color {
        switch id {
        case "google_trends": Color(red: 0.26, green: 0.52, blue: 0.96)
        case "wikipedia": Color(red: 0.47, green: 0.42, blue: 0.86)
        case "youtube": Color(red: 0.93, green: 0.20, blue: 0.20)
        default: .teal
        }
    }

    static func symbol(_ id: String, fallback: String? = nil) -> String {
        switch id {
        case "google_trends": "magnifyingglass"
        case "wikipedia": "book.closed.fill"
        case "youtube": "play.rectangle.fill"
        default: fallback ?? "chart.bar.fill"
        }
    }
}

enum Links {
    private static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text
    }

    static func google(_ keyword: String) -> URL? {
        URL(string: "https://www.google.com/search?q=\(encode(keyword))")
    }

    static func naver(_ keyword: String) -> URL? {
        URL(string: "https://search.naver.com/search.naver?query=\(encode(keyword))")
    }

    static func youtube(_ keyword: String) -> URL? {
        URL(string: "https://www.youtube.com/results?search_query=\(encode(keyword))")
    }

    static func googleTrends(_ keyword: String, region: String) -> URL? {
        URL(string: "https://trends.google.com/trends/explore?date=today%201-m&geo=\(region)&q=\(encode(keyword))")
    }
}
