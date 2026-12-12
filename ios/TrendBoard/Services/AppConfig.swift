import Foundation

enum AppConfig {
    /// GitHub Actions가 수집 결과를 쌓는 trend-data 브랜치의 raw 주소.
    /// 저장소를 포크하거나 이름을 바꿨다면 이 값(또는 앱 설정 화면)을 바꾼다.
    static let defaultDataURL = "https://raw.githubusercontent.com/shiningsoo/trendboard/trend-data"

    static let dataURLKey = "dataBaseURL"
    static let regionKey = "selectedRegion"
    static let periodKey = "selectedPeriod"

    static var storedDataURL: String {
        let value = UserDefaults.standard.string(forKey: dataURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false ? value : nil) ?? defaultDataURL
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
