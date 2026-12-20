import Foundation

public enum TextMatching {
    private static let translitMap: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ж": "zh", "з": "z", "и": "i",
        "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s",
        "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sch",
        "ы": "y", "э": "e", "ю": "yu", "я": "ya", "ь": "", "ъ": "", "і": "i", "ї": "yi", "є": "ye", "ґ": "g"
    ]
    private static let bracketRegex = try! NSRegularExpression(pattern: #"[\(\[\{][^\)\]\}]*[\)\]\}]"#)
    private static let featRegex = try! NSRegularExpression(pattern: #"\s+(feat\.?|ft\.?|featuring)\s+.*$"#, options: [.caseInsensitive])

    /// Нижний регистр, без диакритики (для латиницы), без пунктуации, одиночные пробелы.
    public static func normalize(_ s: String) -> String {
        var t = s.lowercased().replacingOccurrences(of: "ё", with: "е")
        if t.unicodeScalars.allSatisfy({ $0.value < 0x250 }) {
            t = t.folding(options: [.diacriticInsensitive], locale: nil)
        }
        var out = ""
        var lastSpace = true
        for ch in t {
            if ch.isLetter || ch.isNumber { out.append(ch); lastSpace = false }
            else if !lastSpace { out.append(" "); lastSpace = true }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    public static func transliterate(_ s: String) -> String {
        var o = ""
        for ch in s { o += translitMap[ch] ?? String(ch) }
        return o
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }

    private static func ratio(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        let m = max(x.count, y.count)
        return m == 0 ? 1 : 1 - Double(levenshtein(x, y)) / Double(m)
    }

    /// Нечёткое сходство 0...1 (учитывает транслитерацию кириллицы).
    public static func similarity(_ a: String, _ b: String) -> Double {
        let na = normalize(a), nb = normalize(b)
        if na.isEmpty && nb.isEmpty { return 1 }
        if na.isEmpty || nb.isEmpty { return 0 }
        return max(ratio(na, nb), ratio(transliterate(na), transliterate(nb)))
    }

    /// Название без (скобок), "- Remastered 2011" и "feat. ...".
    public static func baseTitle(_ s: String) -> String {
        var t = s
        t = bracketRegex.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length), withTemplate: "")
        if let r = t.range(of: " - ") { t = String(t[..<r.lowerBound]) }
        t = featRegex.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length), withTemplate: "")
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// Только "украшения" названия: содержимое скобок и хвост после " - ".
    public static func decorations(_ s: String) -> String {
        let ns = s as NSString
        var parts = bracketRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
        if let r = s.range(of: " - ") { parts.append(String(s[r.upperBound...])) }
        return parts.joined(separator: " ")
    }

    private static let versionWeights: [String: Double] = [
        "remix": 12, "live": 12, "acoustic": 12, "unplugged": 12, "cover": 12,
        "instrumental": 12, "karaoke": 12, "demo": 12, "remaster": 3
    ]

    public static func versionFlags(_ title: String) -> Set<String> {
        var flags = Set<String>()
        for tok in normalize(decorations(title)).split(separator: " ") {
            let t = String(tok)
            if t == "remastered" || t == "remaster" { flags.insert("remaster") }
            else if versionWeights[t] != nil { flags.insert(t) }
        }
        return flags
    }

    static func versionPenalty(_ a: String, _ b: String) -> Double {
        versionFlags(a).symmetricDifference(versionFlags(b)).reduce(0) { $0 + (versionWeights[$1] ?? 0) }
    }
}

public enum ConfidenceScorer {
    /// Достоверность совпадения 0...100.
    /// Название 40, исполнитель 30, длительность 20, альбом 5, наличие синхронизации 5; штрафы за несовпадение версии.
    public static func score(query q: TrackQuery, candidate c: LyricsCandidate) -> Int {
        var total = 0.0
        total += 40 * TextMatching.similarity(TextMatching.baseTitle(q.title), TextMatching.baseTitle(c.title))

        let qa = TextMatching.normalize(q.artist), ca = TextMatching.normalize(c.artist)
        var artist = TextMatching.similarity(q.artist, c.artist)
        if !qa.isEmpty, !ca.isEmpty, qa.contains(ca) || ca.contains(qa) { artist = max(artist, 0.9) }
        total += 30 * artist

        if let qd = q.duration, let cd = c.duration {
            let d = abs(qd - cd)
            total += d <= 2 ? 20 : (d >= 10 ? 0 : 20 * (10 - d) / 8)
        } else {
            total += 10
        }
        if let qa = q.album, let ca = c.album, !qa.isEmpty, !ca.isEmpty {
            total += 5 * TextMatching.similarity(qa, ca)
        } else {
            total += 2.5
        }
        if c.hasSynced { total += 5 }
        total -= TextMatching.versionPenalty(q.title, c.title)
        return Int(min(100, max(0, total)).rounded())
    }
}
