import Foundation

/// Поиск текста: кеш -> провайдеры по приоритету -> выбор лучшего по достоверности.
/// Ошибки отдельных источников не прерывают поиск и пишутся в `diagnostics`.
public actor SmartLyricsEngine {
    private let providers: [LyricsProvider]
    private let cache: LyricsCache?
    private var inflight: Task<LyricsResult?, Never>?
    public private(set) var diagnostics: [String] = []

    /// Минимальная достоверность, ниже которой результат не принимается.
    public var minConfidence = 60
    /// Если синхронизированный результат не хуже этого порога — остальные источники не опрашиваются.
    public var goodEnough = 85

    public init(providers: [LyricsProvider], cache: LyricsCache? = nil) {
        self.providers = providers; self.cache = cache
    }

    /// Загружает текст для трека. Предыдущий незавершённый запрос отменяется (защита от гонок при смене трека).
    /// Возвращает nil, если текст не найден или запрос устарел.
    public func load(_ query: TrackQuery) async -> LyricsResult? {
        inflight?.cancel()
        let task = Task { await self.find(query) }
        inflight = task
        let result = await task.value
        guard inflight == task, !task.isCancelled else { return nil }
        return result
    }

    public func cancel() { inflight?.cancel(); inflight = nil }

    /// Пользователь вручную выбрал/исправил результат — сохраняем в кеш.
    public func store(_ result: LyricsResult, for query: TrackQuery) {
        cache?.set(result, for: CacheKey.make(query))
    }

    private func log(_ s: String) {
        diagnostics.append(s)
        if diagnostics.count > 100 { diagnostics.removeFirst(diagnostics.count - 100) }
    }

    private func find(_ q: TrackQuery) async -> LyricsResult? {
        let key = CacheKey.make(q)
        if let hit = cache?.get(key) { return hit }

        var bestSynced: (c: LyricsCandidate, score: Int)?
        var bestPlain: (c: LyricsCandidate, score: Int)?

        for p in providers {
            if Task.isCancelled { return nil }
            do {
                for c in try await p.search(q) where !c.instrumental {
                    let s = ConfidenceScorer.score(query: q, candidate: c)
                    if c.hasSynced {
                        if s > (bestSynced?.score ?? -1) { bestSynced = (c, s) }
                    } else if c.hasPlain {
                        if s > (bestPlain?.score ?? -1) { bestPlain = (c, s) }
                    }
                }
            } catch {
                if Task.isCancelled { return nil }
                log("\(p.id): \(error)")
            }
            if let b = bestSynced, b.score >= goodEnough { break }
        }
        if Task.isCancelled { return nil }

        var chosen: (c: LyricsCandidate, score: Int)?
        if let s = bestSynced, s.score >= minConfidence, bestPlain == nil || s.score + 15 >= bestPlain!.score {
            chosen = s
        } else if let p = bestPlain, p.score >= minConfidence {
            chosen = p
        }
        guard let pick = chosen else { return nil }

        var doc = LRCParser.parse(pick.c.synced ?? pick.c.plain ?? "")
        if pick.c.hasSynced, doc.syncQuality == .none, pick.c.hasPlain { doc = LRCParser.parse(pick.c.plain!) }
        guard !doc.lines.isEmpty else { return nil }
        let result = LyricsResult(document: doc, source: pick.c.source, confidence: pick.score,
                                  matchedTitle: pick.c.title, matchedArtist: pick.c.artist)
        cache?.set(result, for: key)
        return result
    }
}
