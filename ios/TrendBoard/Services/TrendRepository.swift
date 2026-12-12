import Foundation

enum TrendError: LocalizedError {
    case invalidBaseURL(String)
    case notFound(String)
    case badStatus(Int)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let value):
            "데이터 저장소 주소가 올바르지 않아요: \(value)"
        case .notFound(let path):
            path == "index.json"
                ? "저장소에 아직 데이터가 없어요. GitHub Actions의 '트렌드 수집'이 한 번 이상 실행됐는지, 저장소가 공개(public)인지 확인해 주세요."
                : "해당 기간의 데이터 파일이 없어요 (\(path))."
        case .badStatus(let code):
            "서버 응답 오류 (HTTP \(code))"
        case .decoding(let detail):
            "데이터 형식을 읽지 못했어요. 앱과 수집기 버전이 맞는지 확인해 주세요. (\(detail))"
        }
    }
}

struct Fetched<Value: Sendable>: Sendable {
    let value: Value
    /// 네트워크 실패로 기기에 저장된 마지막 데이터를 보여주는 경우 true
    let fromCache: Bool
}

/// GitHub(raw.githubusercontent.com)에 쌓인 JSON을 읽는다. 별도 서버 없음.
/// 성공한 응답은 Caches 폴더에 저장해 두고, 오프라인일 때 대신 보여준다.
struct TrendRepository: Sendable {
    let baseURL: URL
    private let session: URLSession
    private let cacheDirectory: URL

    init(baseURLString: String, session: URLSession = .shared) throws {
        var trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), url.host != nil else {
            throw TrendError.invalidBaseURL(baseURLString)
        }
        self.baseURL = url
        self.session = session
        let folder = trimmed.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "default"
        self.cacheDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TrendData", isDirectory: true)
            .appendingPathComponent(String(folder.suffix(120)), isDirectory: true)
    }

    func index() async throws -> Fetched<TrendIndex> {
        // 색인은 항상 새로 받는다(CDN 캐시는 약 5분).
        try await fetch("index.json", policy: .reloadIgnoringLocalCacheData)
    }

    func report(region: String, period: PeriodType, key: String) async throws -> Fetched<PeriodReport> {
        try await fetch("\(region)/\(period.rawValue)/\(key).json", policy: .useProtocolCachePolicy)
    }

    // MARK: - 내부

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func fetch<T: Decodable & Sendable>(_ path: String, policy: URLRequest.CachePolicy) async throws -> Fetched<T> {
        let url = baseURL.appendingPathComponent(path)
        var request = URLRequest(url: url, cachePolicy: policy, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw http.statusCode == 404 ? TrendError.notFound(path) : TrendError.badStatus(http.statusCode)
            }
            let value = try decode(T.self, from: data)
            saveToDisk(data, path: path)
            return Fetched(value: value, fromCache: false)
        } catch let error as TrendError {
            // 404·형식 오류는 캐시로 덮지 않는다(잘못된 주소를 계속 정상처럼 보이게 하지 않도록)
            if case .badStatus = error, let cached: T = loadFromDisk(path) {
                return Fetched(value: cached, fromCache: true)
            }
            throw error
        } catch {
            if let cached: T = loadFromDisk(path) {
                return Fetched(value: cached, fromCache: true)
            }
            throw error
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try Self.makeDecoder().decode(T.self, from: data)
        } catch let DecodingError.keyNotFound(key, context) {
            throw TrendError.decoding("누락된 필드 \(key.stringValue) @ \(context.codingPath.map(\.stringValue).joined(separator: "."))")
        } catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
            throw TrendError.decoding(context.codingPath.map(\.stringValue).joined(separator: "."))
        } catch {
            throw TrendError.decoding(error.localizedDescription)
        }
    }

    private func cacheFile(for path: String) -> URL {
        cacheDirectory.appendingPathComponent(path.replacingOccurrences(of: "/", with: "_"))
    }

    private func saveToDisk(_ data: Data, path: String) {
        do {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try data.write(to: cacheFile(for: path), options: .atomic)
        } catch {
            // 캐시 저장 실패는 무시한다.
        }
    }

    private func loadFromDisk<T: Decodable>(_ path: String) -> T? {
        guard let data = try? Data(contentsOf: cacheFile(for: path)) else { return nil }
        return try? Self.makeDecoder().decode(T.self, from: data)
    }
}
