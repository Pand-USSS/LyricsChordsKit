import Foundation

/// Аппликатуры. -1 — струна не играет, 0 — открытая. Басовые аккорды (/X) игнорируются.
public enum InstrumentDiagrams {
    public struct Shape: Equatable, Codable, Sendable {
        public let frets: [Int]
        public init(frets: [Int]) { self.frets = frets }
    }

    // Гитара EADGBE
    private static let guitarOpen: [String: [Int]] = [
        "C": [-1, 3, 2, 0, 1, 0], "D": [-1, -1, 0, 2, 3, 2], "E": [0, 2, 2, 1, 0, 0],
        "G": [3, 2, 0, 0, 0, 3], "A": [-1, 0, 2, 2, 2, 0],
        "Dm": [-1, -1, 0, 2, 3, 1], "Em": [0, 2, 2, 0, 0, 0], "Am": [-1, 0, 2, 2, 1, 0],
        "C7": [-1, 3, 2, 3, 1, 0], "D7": [-1, -1, 0, 2, 1, 2], "E7": [0, 2, 0, 1, 0, 0],
        "G7": [3, 2, 0, 0, 0, 1], "A7": [-1, 0, 2, 0, 2, 0], "B7": [-1, 2, 1, 2, 0, 2],
        "Dm7": [-1, -1, 0, 2, 1, 1], "Em7": [0, 2, 0, 0, 0, 0], "Am7": [-1, 0, 2, 0, 1, 0],
        "Cmaj7": [-1, 3, 2, 0, 0, 0], "Dmaj7": [-1, -1, 0, 2, 2, 2], "Emaj7": [0, 2, 1, 1, 0, 0],
        "Fmaj7": [-1, -1, 3, 2, 1, 0], "Gmaj7": [3, 2, 0, 0, 0, 2], "Amaj7": [-1, 0, 2, 1, 2, 0]
    ]
    private static let eShapes: [ChordKind: [Int]] = [
        .major: [0, 2, 2, 1, 0, 0], .minor: [0, 2, 2, 0, 0, 0], .dominant7: [0, 2, 0, 1, 0, 0],
        .minor7: [0, 2, 0, 0, 0, 0], .major7: [0, 2, 1, 1, 0, 0]]
    private static let aShapes: [ChordKind: [Int]] = [
        .major: [-1, 0, 2, 2, 2, 0], .minor: [-1, 0, 2, 2, 1, 0], .dominant7: [-1, 0, 2, 0, 2, 0],
        .minor7: [-1, 0, 2, 0, 1, 0], .major7: [-1, 0, 2, 1, 2, 0]]

    private static func shift(_ s: [Int], by f: Int) -> [Int] { s.map { $0 < 0 ? $0 : $0 + f } }

    public static func guitar(_ chord: Chord) -> [Shape] {
        var out: [[Int]] = []
        if let o = guitarOpen[MusicTheory.sharpNames[chord.root] + chord.kind.suffix] { out.append(o) }
        if let e = eShapes[chord.kind] { out.append(shift(e, by: MusicTheory.mod12(chord.root - 4))) }
        if let a = aShapes[chord.kind] { out.append(shift(a, by: MusicTheory.mod12(chord.root - 9))) }
        var seen: [[Int]] = []
        for s in out where !seen.contains(s) && (s.max() ?? 0) <= 15 { seen.append(s) }
        return seen.map(Shape.init)
    }

    // Укулеле GCEA: (форма, питч-класс тоники формы)
    private static let ukeShapes: [ChordKind: [([Int], Int)]] = [
        .major: [([0, 0, 0, 3], 0), ([2, 0, 1, 0], 5), ([0, 2, 3, 2], 7), ([2, 1, 0, 0], 9), ([2, 2, 2, 0], 2)],
        .minor: [([0, 3, 3, 3], 0), ([2, 2, 1, 0], 2), ([2, 0, 0, 0], 9), ([0, 2, 3, 1], 7), ([1, 0, 1, 3], 5)],
        .dominant7: [([0, 0, 0, 1], 0), ([0, 2, 1, 2], 7), ([2, 2, 2, 3], 2), ([0, 1, 0, 0], 9), ([2, 3, 1, 0], 5)],
        .minor7: [([3, 3, 3, 3], 0), ([0, 0, 0, 0], 9), ([2, 2, 1, 3], 2), ([0, 4, 3, 2], 4)],
        .major7: [([0, 0, 0, 2], 0), ([0, 2, 2, 2], 7), ([1, 1, 0, 0], 9)]
    ]

    public static func ukulele(_ chord: Chord) -> [Shape] {
        guard let shapes = ukeShapes[chord.kind] else { return [] }
        let cands = shapes.map { (s, pc) -> (Int, [Int]) in
            let f = MusicTheory.mod12(chord.root - pc)
            return (f, s.map { $0 + f })
        }.filter { ($0.1.max() ?? 0) <= 12 }
        return cands.sorted { $0.0 < $1.0 }.prefix(3).map { Shape(frets: $0.1) }
    }

    /// Бас-гитара: лады корня на струнах E и A.
    public static func bassRootFrets(_ chord: Chord) -> (e: Int, a: Int) {
        (MusicTheory.mod12(chord.root - 4), MusicTheory.mod12(chord.root - 9))
    }

    /// Питч-классы для фортепиано (0 = C).
    public static func pianoPitchClasses(_ chord: Chord) -> [Int] {
        let iv: [Int]
        switch chord.kind {
        case .major: iv = [0, 4, 7]
        case .minor: iv = [0, 3, 7]
        case .dominant7: iv = [0, 4, 7, 10]
        case .minor7: iv = [0, 3, 7, 10]
        case .major7: iv = [0, 4, 7, 11]
        case .diminished: iv = [0, 3, 6]
        case .augmented: iv = [0, 4, 8]
        case .suspended: iv = chord.quality.contains("sus2") ? [0, 2, 7] : [0, 5, 7]
        }
        var pcs = iv.map { MusicTheory.mod12(chord.root + $0) }
        if let b = chord.bass, !pcs.contains(b) { pcs.append(b) }
        return pcs
    }
}
