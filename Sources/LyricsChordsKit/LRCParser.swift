import Foundation

/// Парсер LRC и Enhanced LRC (пословные метки `<mm:ss.xx>`).
public enum LRCParser {
    private static let tsRegex = try! NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]"#)
    private static let metaRegex = try! NSRegularExpression(pattern: #"^\[([A-Za-z#]+):(.*)\]\s*$"#)
    private static let wordRegex = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)>"#)
    private static let plainStampRegex = try! NSRegularExpression(pattern: #"^(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)$"#)

    static func seconds(_ m: String, _ s: String) -> TimeInterval? {
        guard let mi = Double(m), let se = Double(s.replacingOccurrences(of: ":", with: ".")) else { return nil }
        return mi * 60 + se
    }

    /// Разбор строки вида "01:23.45" (без скобок).
    static func timestampSeconds(_ s: String) -> TimeInterval? {
        guard let m = match(plainStampRegex, s) else { return nil }
        return seconds(m.captures[0], m.captures[1])
    }

    private static func match(_ re: NSRegularExpression, _ s: String) -> (captures: [String], length: Int)? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var caps: [String] = []
        for i in 1..<m.numberOfRanges { caps.append(ns.substring(with: m.range(at: i))) }
        return (caps, m.range.length)
    }

    private static func parseWords(_ s: String) -> (text: String, words: [WordTiming]) {
        let ns = s as NSString
        let full = NSRange(location: 0, length: ns.length)
        let ms = wordRegex.matches(in: s, range: full)
        if ms.isEmpty { return (s.trimmingCharacters(in: .whitespaces), []) }
        var words: [WordTiming] = []
        for (i, m) in ms.enumerated() {
            guard let t = seconds(ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2))) else { continue }
            let start = m.range.location + m.range.length
            let end = i + 1 < ms.count ? ms[i + 1].range.location : ns.length
            let w = ns.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: .whitespaces)
            if !w.isEmpty { words.append(WordTiming(time: t, text: w)) }
        }
        let stripped = wordRegex.stringByReplacingMatches(in: s, range: full, withTemplate: "")
        let text = stripped.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
        return (text, words)
    }

    public static func parse(_ input: String) -> LyricsDocument {
        var lines: [LyricLine] = []
        var meta: [String: String] = [:]

        for raw in input.components(separatedBy: .newlines) {
            var rest = raw.trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { lines.append(LyricLine(time: nil, text: "")); continue }

            var times: [TimeInterval] = []
            while let m = match(tsRegex, rest), let t = seconds(m.captures[0], m.captures[1]) {
                times.append(t)
                rest = (rest as NSString).substring(from: m.length)
            }
            if times.isEmpty {
                if let m = match(metaRegex, rest) {
                    meta[m.captures[0].lowercased()] = m.captures[1].trimmingCharacters(in: .whitespaces)
                } else {
                    lines.append(LyricLine(time: nil, text: parseWords(rest).text))
                }
                continue
            }
            let parsed = parseWords(rest)
            for t in times {
                let delta = t - times[0]
                lines.append(LyricLine(time: t, text: parsed.text,
                                       words: parsed.words.map { WordTiming(time: $0.time + delta, text: $0.text) }))
            }
        }

        let hasTimed = lines.contains { $0.time != nil }
        if hasTimed {
            lines.removeAll { $0.time == nil && $0.text.isEmpty }
        } else {
            while lines.first?.text.isEmpty == true { lines.removeFirst() }
            while lines.last?.text.isEmpty == true { lines.removeLast() }
        }

        // [offset:+/-ms]: положительное значение — текст раньше.
        if let o = meta["offset"], let ms = Double(o.replacingOccurrences(of: "+", with: "")), ms != 0 {
            let d = -ms / 1000
            lines = lines.map { l in
                var n = l
                n.time = l.time.map { $0 + d }
                n.words = l.words.map { WordTiming(time: $0.time + d, text: $0.text) }
                return n
            }
        }

        if !lines.isEmpty, lines.allSatisfy({ $0.time != nil }) {
            lines = lines.enumerated()
                .sorted { ($0.element.time!, $0.offset) < ($1.element.time!, $1.offset) }
                .map { $0.element }
        }
        return LyricsDocument(lines: lines, metadata: meta)
    }

    private static func stamp(_ t: TimeInterval, brackets: Bool) -> String {
        let cs = Int((max(0, t) * 100).rounded())
        let s = String(format: "%02d:%02d.%02d", cs / 6000, (cs % 6000) / 100, cs % 100)
        return brackets ? "[\(s)]" : "<\(s)>"
    }

    public static func serialize(_ doc: LyricsDocument) -> String {
        var out: [String] = []
        // offset уже применён при разборе — не записываем повторно.
        for k in doc.metadata.keys.sorted() where k != "offset" { out.append("[\(k):\(doc.metadata[k]!)]") }
        for l in doc.lines {
            guard let t = l.time else { out.append(l.text); continue }
            if l.words.isEmpty {
                out.append(stamp(t, brackets: true) + l.text)
            } else {
                let w = l.words.map { stamp($0.time, brackets: false) + $0.text }.joined(separator: " ")
                out.append(stamp(t, brackets: true) + w)
            }
        }
        return out.joined(separator: "\n")
    }
}
