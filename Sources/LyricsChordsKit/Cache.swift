import Foundation

public enum CacheKey {
    static func fnv1a(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 16)
    }
    public static func make(_ q: TrackQuery) -> String {
        fnv1a(TextMatching.normalize(q.artist) + "|" + TextMatching.normalize(TextMatching.baseTitle(q.title)))
    }
}

public protocol LyricsCache: Sendable {
    func get(_ key: String) -> LyricsResult?
    func set(_ value: LyricsResult, for key: String)
    func clear()
}

public final class MemoryLyricsCache: LyricsCache, @unchecked Sendable {
    private var store: [String: LyricsResult] = [:]
    private let lock = NSLock()
    public init() {}
    public func get(_ key: String) -> LyricsResult? { lock.lock(); defer { lock.unlock() }; return store[key] }
    public func set(_ value: LyricsResult, for key: String) { lock.lock(); store[key] = value; lock.unlock() }
    public func clear() { lock.lock(); store.removeAll(); lock.unlock() }
}

/// Дисковый кеш (JSON-файл на трек) с ограничением числа записей (вытеснение по давности использования).
public final class FileLyricsCache: LyricsCache, @unchecked Sendable {
    private let directory: URL
    private let maxEntries: Int
    private let lock = NSLock()

    public init(directory: URL, maxEntries: Int = 500) {
        self.directory = directory; self.maxEntries = maxEntries
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func url(_ key: String) -> URL { directory.appendingPathComponent(key + ".json") }

    public func get(_ key: String) -> LyricsResult? {
        lock.lock(); defer { lock.unlock() }
        let u = url(key)
        guard let data = try? Data(contentsOf: u), let r = try? JSONDecoder().decode(LyricsResult.self, from: data) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: u.path)
        return r
    }

    public func set(_ value: LyricsResult, for key: String) {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url(key), options: .atomic)
        prune()
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "json" { try? FileManager.default.removeItem(at: f) }
    }

    private func prune() {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? [])
            .filter { $0.pathExtension == "json" }
        guard files.count > maxEntries else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            return a < b
        }
        for f in sorted.prefix(files.count - maxEntries) { try? FileManager.default.removeItem(at: f) }
    }
}
