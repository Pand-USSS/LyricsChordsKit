import Foundation

enum TimeSearch {
    /// Индекс последнего элемента со временем <= t (times отсортирован), либо nil.
    static func lastIndex(atOrBefore t: TimeInterval, in times: [TimeInterval]) -> Int? {
        var lo = 0, hi = times.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if times[mid] <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }
}

/// Текущая строка по позиции воспроизведения. Функция без состояния: перемотка, пауза,
/// повтор и смена трека обрабатываются сами собой — достаточно передавать актуальную позицию.
/// `offset` > 0 показывает строки раньше (компенсация задержки).
public enum LyricsTracker {
    public static func currentIndex(in lines: [LyricLine], at position: TimeInterval, offset: TimeInterval = 0) -> Int? {
        var idx: [Int] = [], times: [TimeInterval] = []
        for (i, l) in lines.enumerated() { if let t = l.time { idx.append(i); times.append(t) } }
        guard let k = TimeSearch.lastIndex(atOrBefore: position + offset, in: times) else { return nil }
        return idx[k]
    }
}

public struct SyncedChordLine: Codable, Equatable, Sendable {
    /// Индекс строки в LyricsDocument либо -1 для строк с собственными метками из файла аккордов.
    public var lyricIndex: Int
    public var time: TimeInterval
    public var timeKind: TimestampKind
    public var text: String
    public var chords: [ChordPlacement]
}

public struct ChordEvent: Codable, Equatable, Sendable {
    public var time: TimeInterval
    public var chord: String
    public var kind: TimestampKind
    public var lineIndex: Int
    public init(time: TimeInterval, chord: String, kind: TimestampKind, lineIndex: Int = -1) {
        self.time = time; self.chord = chord; self.kind = kind; self.lineIndex = lineIndex
    }
}

public enum ChordAligner {
    /// Сопоставляет строки файла аккордов со строками синхронизированного текста.
    /// Монотонное выравнивание (динамическое программирование по нечёткому сходству) +
    /// повторное использование аккордов для повторяющихся строк (припевы).
    public static func align(sheet: ChordSheet, lyrics: LyricsDocument, threshold: Double = 0.55) -> [SyncedChordLine] {
        func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).isEmpty }
        let lyricIdx = lyrics.lines.indices.filter { lyrics.lines[$0].time != nil && !blank(lyrics.lines[$0].text) }
        let sheetIdx = sheet.lines.indices.filter { sheet.lines[$0].time == nil && !blank(sheet.lines[$0].text) }
        let n = sheetIdx.count, m = lyricIdx.count
        var matchOfLyric: [Int: Int] = [:]

        if n > 0 && m > 0 {
            var sim = Array(repeating: Array(repeating: 0.0, count: m), count: n)
            for i in 0..<n {
                for j in 0..<m {
                    sim[i][j] = TextMatching.similarity(sheet.lines[sheetIdx[i]].text, lyrics.lines[lyricIdx[j]].text)
                }
            }
            var dp = Array(repeating: Array(repeating: 0.0, count: m + 1), count: n + 1)
            for i in 1...n {
                for j in 1...m {
                    var best = max(dp[i - 1][j], dp[i][j - 1])
                    if sim[i - 1][j - 1] >= threshold { best = max(best, dp[i - 1][j - 1] + sim[i - 1][j - 1]) }
                    dp[i][j] = best
                }
            }
            var i = n, j = m
            while i > 0 && j > 0 {
                if dp[i][j] == dp[i - 1][j] { i -= 1 }
                else if dp[i][j] == dp[i][j - 1] { j -= 1 }
                else { matchOfLyric[lyricIdx[j - 1]] = sheetIdx[i - 1]; i -= 1; j -= 1 }
            }
        }

        var out: [SyncedChordLine] = []
        for li in lyricIdx {
            let lyric = lyrics.lines[li]
            let time = lyric.time!
            if let si = matchOfLyric[li] {
                let s = sheet.lines[si]
                out.append(SyncedChordLine(lyricIndex: li, time: time, timeKind: .computed, text: s.text, chords: s.chords))
                continue
            }
            // Повтор уже сопоставленной строки (припев, который в файле аккордов записан один раз).
            var bestScore = 0.0
            var bestSheet: Int?
            for lj in matchOfLyric.keys.sorted() {
                let sc = TextMatching.similarity(lyric.text, lyrics.lines[lj].text)
                if sc >= 0.85 && sc > bestScore { bestScore = sc; bestSheet = matchOfLyric[lj] }
            }
            if let si = bestSheet {
                let s = sheet.lines[si]
                out.append(SyncedChordLine(lyricIndex: li, time: time, timeKind: .computed, text: s.text, chords: s.chords))
            } else {
                out.append(SyncedChordLine(lyricIndex: li, time: time, timeKind: .exact, text: lyric.text, chords: []))
            }
        }
        // Строки с собственными метками времени в файле аккордов.
        for l in sheet.lines {
            if let t = l.time {
                out.append(SyncedChordLine(lyricIndex: -1, time: t, timeKind: l.timeKind ?? .exact, text: l.text, chords: l.chords))
            }
        }
        return out.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map { $0.element }
    }
}

/// Плоская шкала аккордов для подсветки текущего/следующего аккорда.
public struct ChordTimeline: Sendable {
    public let events: [ChordEvent]
    /// Максимальная длительность, на которую линейно растягиваются аккорды внутри строки (секунды).
    public static let maxLineSpan: TimeInterval = 6

    public init(events: [ChordEvent]) {
        self.events = events.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map { $0.element }
    }

    /// Время аккордов внутри строки: по пословным меткам (если есть), иначе линейная интерполяция (computed).
    public init(lines: [SyncedChordLine], lyrics: LyricsDocument? = nil, trackDuration: TimeInterval? = nil) {
        var ev: [ChordEvent] = []
        for (k, line) in lines.enumerated() where !line.chords.isEmpty {
            let end = k + 1 < lines.count ? lines[k + 1].time : (trackDuration ?? line.time + 4)
            let span = max(0, min(end - line.time, ChordTimeline.maxLineSpan))
            let len = max(line.text.count, 1)
            let words: [WordTiming] = (line.lyricIndex >= 0 && lyrics != nil && line.lyricIndex < lyrics!.lines.count)
                ? lyrics!.lines[line.lyricIndex].words : []
            for p in line.chords {
                let ratio = Double(min(max(p.charIndex, 0), len)) / Double(len)
                if !words.isEmpty {
                    let wi = min(words.count - 1, Int(ratio * Double(words.count)))
                    ev.append(ChordEvent(time: words[wi].time, chord: p.chord, kind: .exact, lineIndex: k))
                } else if p.charIndex <= 0 {
                    ev.append(ChordEvent(time: line.time, chord: p.chord, kind: line.timeKind, lineIndex: k))
                } else {
                    ev.append(ChordEvent(time: line.time + ratio * span, chord: p.chord, kind: .computed, lineIndex: k))
                }
            }
        }
        self.init(events: ev)
    }

    public func currentIndex(at position: TimeInterval, offset: TimeInterval = 0) -> Int? {
        TimeSearch.lastIndex(atOrBefore: position + offset, in: events.map { $0.time })
    }

    public func nextIndex(at position: TimeInterval, offset: TimeInterval = 0) -> Int? {
        let n = (currentIndex(at: position, offset: offset) ?? -1) + 1
        return n < events.count ? n : nil
    }

    /// true, если до следующего аккорда больше `gap` секунд (вступление/проигрыш).
    public func isInstrumentalGap(at position: TimeInterval, gap: TimeInterval = 10, offset: TimeInterval = 0) -> Bool {
        let t = position + offset
        guard let first = events.first else { return false }
        if t < first.time { return first.time - t > gap }
        guard let n = nextIndex(at: position, offset: offset) else { return false }
        return events[n].time - t > gap
    }
}

/// Запись меток в реальном времени: пользователь нажимает при смене аккорда.
public struct ChordRecorder: Sendable {
    public private(set) var events: [ChordEvent] = []
    public init() {}
    public mutating func tap(chord: String, at position: TimeInterval) {
        events.append(ChordEvent(time: position, chord: chord, kind: .manual))
    }
    public mutating func undo() { _ = events.popLast() }
    public mutating func shiftAll(by delta: TimeInterval) {
        events = events.map { ChordEvent(time: $0.time + delta, chord: $0.chord, kind: $0.kind, lineIndex: $0.lineIndex) }
    }
    public var timeline: ChordTimeline { ChordTimeline(events: events) }
}
