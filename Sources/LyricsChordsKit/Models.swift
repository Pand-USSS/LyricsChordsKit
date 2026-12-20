import Foundation

/// Откуда взята временная метка.
public enum TimestampKind: String, Codable, Sendable { case exact, computed, manual }
/// Качество синхронизации текста.
public enum SyncQuality: String, Codable, Sendable { case none, line, word }

public struct WordTiming: Codable, Equatable, Sendable {
    public var time: TimeInterval
    public var text: String
    public init(time: TimeInterval, text: String) { self.time = time; self.text = text }
}

public struct LyricLine: Codable, Equatable, Sendable {
    public var time: TimeInterval?
    public var text: String
    public var words: [WordTiming]
    public init(time: TimeInterval? = nil, text: String, words: [WordTiming] = []) {
        self.time = time; self.text = text; self.words = words
    }
}

public struct LyricsDocument: Codable, Equatable, Sendable {
    public var lines: [LyricLine]
    public var metadata: [String: String]
    public init(lines: [LyricLine] = [], metadata: [String: String] = [:]) {
        self.lines = lines; self.metadata = metadata
    }

    public var syncQuality: SyncQuality {
        if lines.contains(where: { !$0.words.isEmpty }) { return .word }
        if lines.contains(where: { $0.time != nil }) { return .line }
        return .none
    }

    /// Глобальный сдвиг синхронизации (положительный — строки позже).
    public func shifted(by delta: TimeInterval) -> LyricsDocument {
        var copy = self
        copy.lines = lines.map { l in
            var n = l
            n.time = l.time.map { $0 + delta }
            n.words = l.words.map { WordTiming(time: $0.time + delta, text: $0.text) }
            return n
        }
        return copy
    }
}

public struct ChordPlacement: Codable, Equatable, Sendable {
    public var chord: String
    /// Позиция в символах (Character) в `ChordLine.text`.
    public var charIndex: Int
    public init(chord: String, charIndex: Int) { self.chord = chord; self.charIndex = charIndex }
}

public struct ChordLine: Codable, Equatable, Sendable {
    public var text: String
    public var chords: [ChordPlacement]
    public var time: TimeInterval?
    public var timeKind: TimestampKind?
    public var section: String?
    public init(text: String, chords: [ChordPlacement] = [], time: TimeInterval? = nil,
                timeKind: TimestampKind? = nil, section: String? = nil) {
        self.text = text; self.chords = chords; self.time = time
        self.timeKind = timeKind; self.section = section
    }
}

public struct ChordSheet: Codable, Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var key: String?
    public var capo: Int
    public var lines: [ChordLine]
    public init(title: String? = nil, artist: String? = nil, key: String? = nil,
                capo: Int = 0, lines: [ChordLine] = []) {
        self.title = title; self.artist = artist; self.key = key; self.capo = capo; self.lines = lines
    }
}

public struct TrackQuery: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var album: String?
    public var duration: TimeInterval?
    public var isrc: String?
    public init(title: String, artist: String, album: String? = nil,
                duration: TimeInterval? = nil, isrc: String? = nil) {
        self.title = title; self.artist = artist; self.album = album
        self.duration = duration; self.isrc = isrc
    }
}

public struct LyricsCandidate: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var album: String?
    public var duration: TimeInterval?
    public var synced: String?
    public var plain: String?
    public var instrumental: Bool
    public var source: String
    public init(title: String, artist: String, album: String? = nil, duration: TimeInterval? = nil,
                synced: String? = nil, plain: String? = nil, instrumental: Bool = false, source: String) {
        self.title = title; self.artist = artist; self.album = album; self.duration = duration
        self.synced = synced; self.plain = plain; self.instrumental = instrumental; self.source = source
    }
    public var hasSynced: Bool { !(synced ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var hasPlain: Bool { !(plain ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

public struct LyricsResult: Codable, Equatable, Sendable {
    public var document: LyricsDocument
    public var source: String
    /// Достоверность совпадения 0...100.
    public var confidence: Int
    public var matchedTitle: String
    public var matchedArtist: String
    public init(document: LyricsDocument, source: String, confidence: Int,
                matchedTitle: String, matchedArtist: String) {
        self.document = document; self.source = source; self.confidence = confidence
        self.matchedTitle = matchedTitle; self.matchedArtist = matchedArtist
    }
}
