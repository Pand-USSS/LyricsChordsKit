import Foundation

public enum TextDecoding {
    /// UTF-8 → UTF-16 → Windows-1251 (частый случай для русских .txt/.lrc).
    public static func decode(_ data: Data) -> String? {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .windowsCP1251)
    }
}

public enum ChordSheetParser {
    private static let directiveRegex = try! NSRegularExpression(pattern: #"^\{\s*([A-Za-z_]+)\s*(?::\s*(.*?))?\s*\}\s*$"#)
    private static let sectionWords = try! NSRegularExpression(
        pattern: #"^(intro|verse|chorus|pre-chorus|bridge|outro|interlude|solo|припев|куплет|проигрыш|вступление|бридж)\b.{0,16}$"#,
        options: [.caseInsensitive])

    /// Автоопределение формата: ChordPro (директивы или [Аккорд]) либо аккорды над строками.
    public static func parse(_ text: String) -> ChordSheet {
        looksLikeChordPro(text) ? parseChordPro(text) : parseChordsOverLyrics(text)
    }

    public static func parse(data: Data, fileExtension: String) throws -> ChordSheet {
        if fileExtension.lowercased() == "json" { return try JSONDecoder().decode(ChordSheet.self, from: data) }
        guard let s = TextDecoding.decode(data) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return parse(s)
    }

    public static func load(url: URL) throws -> ChordSheet {
        try parse(data: Data(contentsOf: url), fileExtension: url.pathExtension)
    }

    static func looksLikeChordPro(_ text: String) -> Bool {
        for line in text.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if match(directiveRegex, t) != nil { return true }
            var rest = Substring(t)
            while let o = rest.firstIndex(of: "["), let c = rest[o...].firstIndex(of: "]") {
                if Chord(String(rest[rest.index(after: o)..<c])) != nil { return true }
                rest = rest[rest.index(after: c)...]
            }
        }
        return false
    }

    private static func match(_ re: NSRegularExpression, _ s: String) -> [String?]? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
    }

    // MARK: ChordPro

    public static func parseChordPro(_ text: String) -> ChordSheet {
        var sheet = ChordSheet()
        var section: String?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("#") { continue }
            if let g = match(directiveRegex, line) {
                let name = (g[0] ?? "").lowercased()
                let value = (g[1] ?? "").trimmingCharacters(in: .whitespaces)
                switch name {
                case "title", "t": sheet.title = value
                case "artist", "a": sheet.artist = value
                case "key": sheet.key = value
                case "capo": sheet.capo = Int(value) ?? 0
                case "comment", "c", "ci", "cb", "comment_italic", "comment_box": section = value.isEmpty ? nil : value
                case "start_of_chorus", "soc": section = value.isEmpty ? "Chorus" : value
                case "start_of_verse", "sov": section = value.isEmpty ? "Verse" : value
                case "start_of_bridge", "sob": section = value.isEmpty ? "Bridge" : value
                case "end_of_chorus", "eoc", "end_of_verse", "eov", "end_of_bridge", "eob": section = nil
                default: break
                }
                continue
            }
            sheet.lines.append(parseLyricLine(line, section: section))
        }
        return sheet
    }

    private static func parseLyricLine(_ raw: String, section: String?) -> ChordLine {
        let chars = Array(raw)
        var text = ""
        var count = 0
        var chords: [ChordPlacement] = []
        var time: TimeInterval?
        var i = 0
        while i < chars.count {
            if chars[i] == "[", let close = chars[(i + 1)...].firstIndex(of: "]") {
                let inner = String(chars[(i + 1)..<close]).trimmingCharacters(in: .whitespaces)
                if let t = LRCParser.timestampSeconds(inner) {
                    if time == nil { time = t }
                } else if !inner.isEmpty {
                    chords.append(ChordPlacement(chord: inner, charIndex: count))
                }
                i = close + 1
                continue
            }
            text.append(chars[i]); count += 1; i += 1
        }
        return ChordLine(text: text, chords: chords, time: time, timeKind: time == nil ? nil : .exact, section: section)
    }

    // MARK: Аккорды над строками

    private static func tokens(_ line: String) -> [(String, Int)] {
        var out: [(String, Int)] = []
        var cur = ""
        var start = 0
        for (i, ch) in line.enumerated() {
            if ch == " " || ch == "\t" {
                if !cur.isEmpty { out.append((cur, start)); cur = "" }
            } else {
                if cur.isEmpty { start = i }
                cur.append(ch)
            }
        }
        if !cur.isEmpty { out.append((cur, start)) }
        return out
    }

    static func isChordLine(_ line: String) -> Bool {
        let toks = tokens(line)
        guard !toks.isEmpty else { return false }
        let fillers: Set<String> = ["|", "-", "/", "N.C.", "x2", "x3", "x4"]
        var real = 0
        for (t, _) in toks {
            if Chord(t) != nil { real += 1 } else if !fillers.contains(t) { return false }
        }
        return real > 0
    }

    private static func sectionLabel(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("["), t.hasSuffix("]"), t.count > 2, !t.dropFirst().dropLast().contains("[") {
            return String(t.dropFirst().dropLast())
        }
        if t.count <= 24, match(sectionWords, t) != nil { return t.trimmingCharacters(in: CharacterSet(charactersIn: ":")) }
        return nil
    }

    public static func parseChordsOverLyrics(_ text: String) -> ChordSheet {
        var sheet = ChordSheet()
        let src = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\r")) }
        var section: String?
        var i = 0
        while i < src.count {
            let line = src[i]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                sheet.lines.append(ChordLine(text: "", section: section)); i += 1; continue
            }
            if !isChordLine(line), let s = sectionLabel(line) { section = s; i += 1; continue }
            if isChordLine(line) {
                let placements = tokens(line).filter { Chord($0.0) != nil || $0.0 == "N.C." }
                    .map { ChordPlacement(chord: $0.0, charIndex: $0.1) }
                if i + 1 < src.count, !src[i + 1].trimmingCharacters(in: .whitespaces).isEmpty, !isChordLine(src[i + 1]) {
                    sheet.lines.append(ChordLine(text: src[i + 1], chords: placements, section: section))
                    i += 2
                } else {
                    sheet.lines.append(ChordLine(text: "", chords: placements, section: section))
                    i += 1
                }
                continue
            }
            sheet.lines.append(ChordLine(text: line, section: section))
            i += 1
        }
        return sheet
    }
}

public enum ChordProWriter {
    public static func write(_ sheet: ChordSheet) -> String {
        var out: [String] = []
        if let t = sheet.title { out.append("{title: \(t)}") }
        if let a = sheet.artist { out.append("{artist: \(a)}") }
        if let k = sheet.key { out.append("{key: \(k)}") }
        if sheet.capo != 0 { out.append("{capo: \(sheet.capo)}") }
        for l in sheet.lines {
            var chars = Array(l.text)
            for p in l.chords.sorted(by: { $0.charIndex > $1.charIndex }) {
                let idx = min(max(0, p.charIndex), chars.count)
                chars.insert(contentsOf: Array("[\(p.chord)]"), at: idx)
            }
            out.append(String(chars))
        }
        return out.joined(separator: "\n")
    }
}
