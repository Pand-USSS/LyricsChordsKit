import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ProviderError: Error, Equatable {
    case badResponse
    case rateLimited
    case http(Int)
}

public protocol LyricsProvider: Sendable {
    var id: String { get }
    func search(_ query: TrackQuery) async throws -> [LyricsCandidate]
}

/// Ограничитель частоты запросов: не чаще одного запроса за `interval`.
public actor RateLimiter {
    private var last = Date.distantPast
    private let interval: TimeInterval
    public init(interval: TimeInterval) { self.interval = interval }
    public func wait() async {
        let now = Date()
        let next = last.addingTimeInterval(interval)
        last = max(now, next)
        if next > now { try? await Task.sleep(nanoseconds: UInt64(next.timeIntervalSince(now) * 1_000_000_000)) }
    }
}

/// HTTP с повторами и экспоненциальной задержкой на 429/5xx (учитывает Retry-After).
public struct HTTPClient: @unchecked Sendable {
    public var session: URLSession
    public var maxRetries: Int
    public init(session: URLSession = .shared, maxRetries: Int = 3) {
        self.session = session; self.maxRetries = maxRetries
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            let (data, resp) = try await session.data(for: request)
            guard let http = resp as? HTTPURLResponse else { throw ProviderError.badResponse }
            if http.statusCode == 429 || (500...599).contains(http.statusCode) {
                if attempt >= maxRetries {
                    throw http.statusCode == 429 ? ProviderError.rateLimited : ProviderError.http(http.statusCode)
                }
                let retryAfter = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "")
                let delay = min(retryAfter ?? pow(2.0, Double(attempt)), 30)
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                attempt += 1
                continue
            }
            return (data, http)
        }
    }
}

private let userAgent = "LyricsChordsKit/0.1 (https://github.com/your-name/LyricsChordsKit)"

/// LRCLIB (https://lrclib.net) — открытый API без ключа.
public struct LRCLIBProvider: LyricsProvider {
    public let id = "lrclib"
    private let http: HTTPClient
    private let limiter: RateLimiter
    private let baseURL: URL

    public init(http: HTTPClient = HTTPClient(), baseURL: URL = URL(string: "https://lrclib.net")!, minInterval: TimeInterval = 0.2) {
        self.http = http; self.baseURL = baseURL; self.limiter = RateLimiter(interval: minInterval)
    }

    private struct Item: Decodable {
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    public func search(_ q: TrackQuery) async throws -> [LyricsCandidate] {
        let title = TextMatching.baseTitle(q.title)
        var out = try await fetch([("track_name", title), ("artist_name", q.artist)])
        if out.isEmpty { out = try await fetch([("q", "\(title) \(q.artist)")]) }
        return out
    }

    private func fetch(_ params: [(String, String)]) async throws -> [LyricsCandidate] {
        await limiter.wait()
        var comps = URLComponents(url: baseURL.appendingPathComponent("api/search"), resolvingAgainstBaseURL: false)!
        comps.queryItems = params.map { URLQueryItem(name: $0.0, value: $0.1) }
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 15
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await http.data(for: req)
        if resp.statusCode == 404 { return [] }
        guard (200...299).contains(resp.statusCode) else { throw ProviderError.http(resp.statusCode) }
        let items = try JSONDecoder().decode([Item].self, from: data)
        return items.map {
            LyricsCandidate(title: $0.trackName ?? "", artist: $0.artistName ?? "", album: $0.albumName,
                            duration: $0.duration, synced: $0.syncedLyrics, plain: $0.plainLyrics,
                            instrumental: $0.instrumental ?? false, source: "lrclib")
        }
    }
}

/// Lyrics.ovh (https://lyricsovh.docs.apiary.io) — только обычный текст, без синхронизации.
public struct LyricsOvhProvider: LyricsProvider {
    public let id = "lyrics.ovh"
    private let http: HTTPClient
    private let limiter: RateLimiter
    private let baseURL: String

    public init(http: HTTPClient = HTTPClient(), baseURL: String = "https://api.lyrics.ovh/v1", minInterval: TimeInterval = 0.5) {
        self.http = http; self.baseURL = baseURL; self.limiter = RateLimiter(interval: minInterval)
    }

    private struct Response: Decodable { let lyrics: String? }

    public func search(_ q: TrackQuery) async throws -> [LyricsCandidate] {
        await limiter.wait()
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let title = TextMatching.baseTitle(q.title)
        guard let a = q.artist.addingPercentEncoding(withAllowedCharacters: allowed),
              let t = title.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "\(baseURL)/\(a)/\(t)") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await http.data(for: req)
        if resp.statusCode == 404 { return [] }
        guard (200...299).contains(resp.statusCode) else { throw ProviderError.http(resp.statusCode) }
        let r = try JSONDecoder().decode(Response.self, from: data)
        guard let text = r.lyrics, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        // API не возвращает метаданные: считаем, что нашли то, что запрошено.
        return [LyricsCandidate(title: title, artist: q.artist, album: nil, duration: q.duration,
                                synced: nil, plain: text, source: "lyrics.ovh")]
    }
}

/// Импорт локальных файлов LRC/TXT.
public enum LyricsImporter {
    public static func load(url: URL) throws -> LyricsDocument {
        let data = try Data(contentsOf: url)
        guard let s = TextDecoding.decode(data) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return LRCParser.parse(s)
    }
}
