import Foundation

public enum ChordKind: String, Sendable {
    case major, minor, dominant7, minor7, major7, diminished, augmented, suspended
    var suffix: String {
        switch self {
        case .major: return ""
        case .minor: return "m"
        case .dominant7: return "7"
        case .minor7: return "m7"
        case .major7: return "maj7"
        case .diminished: return "dim"
        case .augmented: return "aug"
        case .suspended: return "sus"
        }
    }
    var isMajorish: Bool { [.major, .dominant7, .major7, .suspended].contains(self) }
    var isMinorish: Bool { self == .minor || self == .minor7 }
}

public enum MusicTheory {
    public static let sharpNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    public static let flatNames = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    static func mod12(_ n: Int) -> Int { ((n % 12) + 12) % 12 }

    public static func noteName(_ pc: Int, flats: Bool) -> String {
        (flats ? flatNames : sharpNames)[mod12(pc)]
    }

    public static func pitchClass(_ name: String) -> Int? {
        guard let first = name.first else { return nil }
        let base: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        guard var pc = base[first] else { return nil }
        let rest = name.dropFirst()
        if rest == "#" { pc += 1 } else if rest == "b" { pc -= 1 } else if !rest.isEmpty { return nil }
        return mod12(pc)
    }

    /// "Am", "F#m", "Bb", "C" -> (тоника, минор?)
    public static func parseKey(_ s: String) -> (tonic: Int, minor: Bool)? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let first = t.first else { return nil }
        var rootLen = 1
        if t.count > 1 {
            let second = t[t.index(after: t.startIndex)]
            if second == "#" || second == "b" { rootLen = 2 }
        }
        let root = String(t.prefix(rootLen))
        let rest = String(t.dropFirst(rootLen))
        guard first.isLetter, let pc = pitchClass(root) else { return nil }
        if rest.isEmpty || rest == "maj" || rest == "major" { return (pc, false) }
        if rest == "m" || rest == "min" || rest == "minor" { return (pc, true) }
        return nil
    }

    public static func keyName(tonic: Int, minor: Bool, flats: Bool) -> String {
        noteName(tonic, flats: flats) + (minor ? "m" : "")
    }

    public static func prefersFlats(tonic: Int, minor: Bool) -> Bool {
        let flatMajorKeys: Set<Int> = [5, 10, 3, 8, 1, 6] // F Bb Eb Ab Db Gb
        return flatMajorKeys.contains(mod12(minor ? tonic + 3 : tonic))
    }

    /// Оценка тональности по набору аккордов (эвристика: диатонические совпадения + тоника в начале/конце).
    public static func estimateKey(from chords: [Chord]) -> (tonic: Int, minor: Bool)? {
        guard let first = chords.first, let last = chords.last else { return nil }
        var best: (score: Double, tonic: Int, minor: Bool)?
        for t in 0..<12 {
            var d = 0.0
            for c in chords {
                let degree = mod12(c.root - t)
                let ok: Bool
                switch degree {
                case 0, 5, 7: ok = c.kind.isMajorish
                case 2, 4, 9: ok = c.kind.isMinorish
                case 11: ok = c.kind == .diminished || c.kind.isMinorish
                default: ok = false
                }
                if ok { d += 1 }
            }
            var maj = d
            if first.root == t && first.kind.isMajorish { maj += 0.5 }
            if last.root == t && last.kind.isMajorish { maj += 1 }
            let rel = mod12(t + 9)
            var mnr = d
            if first.root == rel && first.kind.isMinorish { mnr += 0.5 }
            if last.root == rel && last.kind.isMinorish { mnr += 1 }
            if best == nil || maj > best!.score { best = (maj, t, false) }
            if mnr > best!.score { best = (mnr, rel, true) }
        }
        return best.map { ($0.tonic, $0.minor) }
    }
}

public struct Chord: Equatable, Hashable, Sendable {
    public let root: Int
    public let rootUsesFlat: Bool
    public let quality: String
    public let bass: Int?
    public let bassUsesFlat: Bool

    private static let regex = try! NSRegularExpression(
        pattern: #"^([A-G][#b]?)((?:maj|Maj|min|Min|m|M|dim|aug|sus|add|°|ø|\+|-|#|b|\d|\(|\))*)(?:/([A-G][#b]?))?$"#)

    init(root: Int, rootUsesFlat: Bool, quality: String, bass: Int?, bassUsesFlat: Bool) {
        self.root = root; self.rootUsesFlat = rootUsesFlat; self.quality = quality
        self.bass = bass; self.bassUsesFlat = bassUsesFlat
    }

    public init?(_ symbol: String) {
        let s = symbol.trimmingCharacters(in: .whitespaces)
        let ns = s as NSString
        guard let m = Chord.regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
              let rootName = Optional(ns.substring(with: m.range(at: 1))),
              let rootPC = MusicTheory.pitchClass(rootName) else { return nil }
        let q = ns.substring(with: m.range(at: 2))
        var bassPC: Int?
        var bassFlat = false
        if m.range(at: 3).location != NSNotFound {
            let b = ns.substring(with: m.range(at: 3))
            bassPC = MusicTheory.pitchClass(b)
            bassFlat = b.hasSuffix("b")
        }
        self.init(root: rootPC, rootUsesFlat: rootName.hasSuffix("b"), quality: q, bass: bassPC, bassUsesFlat: bassFlat)
    }

    public var kind: ChordKind {
        let q = quality
        let hasSeventhPlus = q.contains("7") || q.contains("9") || q.contains("11") || q.contains("13")
        if q.hasPrefix("dim") || q.hasPrefix("°") { return .diminished }
        if q.hasPrefix("ø") { return .minor7 }
        if q.hasPrefix("aug") || q.hasPrefix("+") { return .augmented }
        if q.hasPrefix("sus") { return .suspended }
        if q.hasPrefix("maj") || q.hasPrefix("Maj") || (q.hasPrefix("M") && !q.hasPrefix("Min")) {
            return hasSeventhPlus ? .major7 : .major
        }
        if q.hasPrefix("m") || q.hasPrefix("Min") || q.hasPrefix("-") {
            return hasSeventhPlus ? .minor7 : .minor
        }
        return hasSeventhPlus ? .dominant7 : .major
    }

    public var name: String {
        var s = MusicTheory.noteName(root, flats: rootUsesFlat) + quality
        if let b = bass { s += "/" + MusicTheory.noteName(b, flats: bassUsesFlat) }
        return s
    }

    public func transposed(by n: Int, preferFlats: Bool? = nil) -> Chord {
        let flats = preferFlats ?? rootUsesFlat
        return Chord(root: MusicTheory.mod12(root + n), rootUsesFlat: flats, quality: quality,
                     bass: bass.map { MusicTheory.mod12($0 + n) }, bassUsesFlat: flats)
    }

    /// Форма аппликатуры при каподастре на `capo` ладу (звучащий аккорд -> форма пальцев).
    public func withCapo(_ capo: Int, preferFlats: Bool? = nil) -> Chord {
        transposed(by: -capo, preferFlats: preferFlats)
    }

    /// Упрощение до трезвучия без баса: Cmaj7/E -> C, Am7 -> Am, Bdim7 -> Bdim.
    public var simplified: Chord {
        let q: String
        switch kind {
        case .minor7: q = "m"
        case .dominant7, .major7: q = ""
        default: q = kind.suffix
        }
        return Chord(root: root, rootUsesFlat: rootUsesFlat, quality: q, bass: nil, bassUsesFlat: false)
    }

    /// Транспонирует строку-символ; нераспознанные символы (N.C. и т.п.) возвращает без изменений.
    public static func transposeSymbol(_ s: String, by n: Int, preferFlats: Bool? = nil) -> String {
        Chord(s)?.transposed(by: n, preferFlats: preferFlats).name ?? s
    }
}

public extension ChordSheet {
    var chordObjects: [Chord] { lines.flatMap { $0.chords }.compactMap { Chord($0.chord) } }

    /// Тональность из метаданных либо оценка по аккордам (только оценка!).
    var detectedKey: String? {
        if let k = key, !k.isEmpty { return k }
        guard let est = MusicTheory.estimateKey(from: chordObjects) else { return nil }
        return MusicTheory.keyName(tonic: est.tonic, minor: est.minor,
                                   flats: MusicTheory.prefersFlats(tonic: est.tonic, minor: est.minor))
    }

    private func mapChords(_ f: (String) -> String) -> ChordSheet {
        var copy = self
        copy.lines = lines.map { l in
            var n = l
            n.chords = l.chords.map { ChordPlacement(chord: f($0.chord), charIndex: $0.charIndex) }
            return n
        }
        return copy
    }

    /// Транспонирование отображаемых аккордов (аудио не затрагивается).
    func transposed(by n: Int) -> ChordSheet { displayed(transpose: n, capo: 0, simplify: false) }

    /// transpose — полутоны (−12…+12); capo — лад каподастра; chords показываются как формы для игры с каподастром.
    func displayed(transpose: Int, capo: Int, simplify: Bool) -> ChordSheet {
        let keyInfo = key.flatMap(MusicTheory.parseKey) ?? MusicTheory.estimateKey(from: chordObjects)
        let shift = transpose - capo
        var flats: Bool?
        var newKey = key
        if let k = keyInfo {
            flats = MusicTheory.prefersFlats(tonic: MusicTheory.mod12(k.tonic + shift), minor: k.minor)
            if key != nil {
                let soundingFlats = MusicTheory.prefersFlats(tonic: MusicTheory.mod12(k.tonic + transpose), minor: k.minor)
                newKey = MusicTheory.keyName(tonic: MusicTheory.mod12(k.tonic + transpose), minor: k.minor, flats: soundingFlats)
            }
        }
        var out = mapChords { sym in
            guard let c = Chord(sym) else { return sym }
            let t = c.transposed(by: shift, preferFlats: flats)
            return (simplify ? t.simplified : t).name
        }
        out.key = newKey
        return out
    }
}
