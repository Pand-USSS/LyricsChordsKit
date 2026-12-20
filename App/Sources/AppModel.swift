import SwiftUI
import AVFoundation
import LyricsChordsKit

struct DisplayLine: Identifiable {
    let id: Int
    let time: TimeInterval?
    let text: String
    let chords: [ChordPlacement]
}

struct CurrentChord {
    let idx: Int
    let lineIndex: Int
    let ordinal: Int
    let chord: String
}

@MainActor
final class AppModel: ObservableObject {
    @Published var title = ""
    @Published var artist = ""
    @Published var album = ""
    @Published var durationText = ""
    @Published var lyrics: LyricsResult?
    @Published var sheet: ChordSheet?
    @Published var synced: [SyncedChordLine] = []
    @Published var timeline = ChordTimeline(events: [])
    @Published var status = "Введите название и исполнителя, затем нажмите «Найти текст»."
    @Published var isLoading = false
    @Published var position: TimeInterval = 0
    @Published var isPlaying = false
    @Published var trackLength: TimeInterval = 0

    private(set) var engine: SmartLyricsEngine
    private let cache: FileLyricsCache
    private let baseDir: URL
    private var timer: Timer?
    private var lastTick = Date()
    private var audio: AVAudioPlayer?
    private var keyInfo: (tonic: Int, minor: Bool)?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LyricsChords", isDirectory: true)
        try? FileManager.default.createDirectory(at: base.appendingPathComponent("sheets"), withIntermediateDirectories: true)
        let c = FileLyricsCache(directory: base.appendingPathComponent("lyrics"), maxEntries: 500)
        self.baseDir = base
        self.cache = c
        self.engine = AppModel.makeEngine(cache: c)
    }

    static func makeEngine(cache: LyricsCache) -> SmartLyricsEngine {
        let d = UserDefaults.standard
        var p: [LyricsProvider] = []
        if (d.object(forKey: "useLRCLIB") as? Bool) ?? true { p.append(LRCLIBProvider()) }
        if (d.object(forKey: "useOvh") as? Bool) ?? true { p.append(LyricsOvhProvider()) }
        return SmartLyricsEngine(providers: p, cache: cache)
    }

    func rebuildEngine() { engine = AppModel.makeEngine(cache: cache) }
    func clearCache() { cache.clear(); status = "Кеш текстов очищен." }

    // MARK: Поиск

    private var currentQuery: TrackQuery {
        TrackQuery(title: title, artist: artist, album: album.isEmpty ? nil : album, duration: Double(durationText))
    }

    func search() {
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty else { status = "Введите название."; return }
        let q = currentQuery
        isLoading = true
        status = "Поиск…"
        lyrics = nil
        position = 0
        pause()
        loadStoredSheet(for: q)
        Task {
            let r = await engine.load(q)
            guard q.title == title, q.artist == artist else { return }
            isLoading = false
            if let r = r {
                lyrics = r
                status = "Найдено: \(r.source), достоверность \(r.confidence)%"
            } else {
                status = "Текст не найден (или поиск отменён). Можно импортировать LRC/TXT вручную."
            }
            rebuildSync()
        }
    }

    // MARK: Аккорды и синхронизация

    private func sheetURL(for q: TrackQuery) -> URL {
        baseDir.appendingPathComponent("sheets/\(CacheKey.make(q)).json")
    }

    private func loadStoredSheet(for q: TrackQuery) {
        if let data = try? Data(contentsOf: sheetURL(for: q)),
           let s = try? JSONDecoder().decode(ChordSheet.self, from: data) {
            applySheet(s, save: false)
        } else {
            applySheet(nil, save: false)
        }
    }

    private func applySheet(_ s: ChordSheet?, save: Bool) {
        sheet = s
        keyInfo = s.flatMap { $0.key.flatMap(MusicTheory.parseKey) ?? MusicTheory.estimateKey(from: $0.chordObjects) }
        if save, let s = s, let data = try? JSONEncoder().encode(s) {
            try? data.write(to: sheetURL(for: currentQuery), options: .atomic)
        }
        rebuildSync()
    }

    func rebuildSync() {
        if let doc = lyrics?.document, let sheet = sheet, doc.syncQuality != .none {
            synced = ChordAligner.align(sheet: sheet, lyrics: doc)
            timeline = ChordTimeline(lines: synced, lyrics: doc, trackDuration: trackLength > 0 ? trackLength : nil)
        } else {
            synced = []
            timeline = ChordTimeline(events: [])
        }
    }

    var displayLines: [DisplayLine] {
        if !synced.isEmpty {
            return synced.enumerated().map { DisplayLine(id: $0.offset, time: $0.element.time, text: $0.element.text, chords: $0.element.chords) }
        }
        if let s = sheet {
            return s.lines.enumerated().map { DisplayLine(id: $0.offset, time: $0.element.time, text: $0.element.text, chords: $0.element.chords) }
        }
        if let d = lyrics?.document {
            return d.lines.enumerated().map { DisplayLine(id: $0.offset, time: $0.element.time, text: $0.element.text, chords: []) }
        }
        return []
    }

    var syncSummary: String {
        var parts: [String] = []
        if let d = lyrics?.document {
            switch d.syncQuality {
            case .none: parts.append("текст: без синхронизации")
            case .line: parts.append("текст: построчно")
            case .word: parts.append("текст: пословно")
            }
        } else {
            parts.append("текста нет")
        }
        if sheet == nil {
            parts.append("аккордов нет")
        } else if synced.isEmpty {
            parts.append("аккорды: без привязки ко времени")
        } else {
            let kinds = Set(timeline.events.map { $0.kind })
            if kinds == [.exact] { parts.append("аккорды: точные метки") }
            else if kinds.contains(.manual) { parts.append("аккорды: есть ручные метки") }
            else { parts.append("аккорды: вычислены по тексту (приблизительно)") }
        }
        return parts.joined(separator: " · ")
    }

    func currentEvent(offset: Double) -> CurrentChord? {
        guard let i = timeline.currentIndex(at: position, offset: offset) else { return nil }
        let e = timeline.events[i]
        let ord = timeline.events[0..<i].filter { $0.lineIndex == e.lineIndex }.count
        return CurrentChord(idx: i, lineIndex: e.lineIndex, ordinal: ord, chord: e.chord)
    }

    func nextChord(offset: Double) -> String? {
        timeline.nextIndex(at: position, offset: offset).map { timeline.events[$0].chord }
    }

    func display(_ sym: String, transpose: Int, capo: Int, simplify: Bool) -> String {
        guard let c = Chord(sym) else { return sym }
        let shift = transpose - capo
        var flats: Bool?
        if let k = keyInfo {
            flats = MusicTheory.prefersFlats(tonic: ((k.tonic + shift) % 12 + 12) % 12, minor: k.minor)
        }
        let t = c.transposed(by: shift, preferFlats: flats)
        return (simplify ? t.simplified : t).name
    }

    func keyLabel(transpose: Int) -> String? {
        guard let k = keyInfo else { return nil }
        let tonic = ((k.tonic + transpose) % 12 + 12) % 12
        let name = MusicTheory.keyName(tonic: tonic, minor: k.minor, flats: MusicTheory.prefersFlats(tonic: tonic, minor: k.minor))
        return sheet?.key == nil ? name + " (оценка)" : name
    }

    // MARK: Импорт

    private func readScoped<T>(_ url: URL, _ body: (URL) throws -> T) rethrows -> T {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        return try body(url)
    }

    func importLyrics(url: URL) {
        do {
            let doc = try readScoped(url) { try LyricsImporter.load(url: $0) }
            let r = LyricsResult(document: doc, source: "файл", confidence: 100, matchedTitle: title, matchedArtist: artist)
            lyrics = r
            let q = currentQuery
            Task { await engine.store(r, for: q) }
            status = "Текст импортирован (\(doc.lines.count) строк)."
            rebuildSync()
        } catch {
            status = "Не удалось прочитать файл текста: \(error.localizedDescription)"
        }
    }

    func importChords(url: URL) {
        do {
            let s = try readScoped(url) { try ChordSheetParser.load(url: $0) }
            if title.isEmpty, let t = s.title { title = t }
            if artist.isEmpty, let a = s.artist { artist = a }
            applySheet(s, save: true)
            status = "Аккорды импортированы (\(s.chordObjects.count) шт.)."
        } catch {
            status = "Не удалось прочитать файл аккордов: \(error.localizedDescription)"
        }
    }

    func importAudio(url: URL) {
        do {
            let dest = baseDir.appendingPathComponent("current-audio." + (url.pathExtension.isEmpty ? "m4a" : url.pathExtension))
            try readScoped(url) { u in
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: u, to: dest)
            }
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            let a = try AVAudioPlayer(contentsOf: dest)
            a.prepareToPlay()
            pause()
            audio = a
            trackLength = a.duration
            position = 0
            if durationText.isEmpty { durationText = String(Int(a.duration)) }
            status = "Аудио загружено: воспроизведение внутри приложения."
            rebuildSync()
        } catch {
            status = "Не удалось открыть аудио: \(error.localizedDescription)"
        }
    }

    // MARK: Часы воспроизведения

    var sliderMax: Double {
        if trackLength > 0 { return trackLength }
        if let d = Double(durationText), d > 0 { return d }
        let last = displayLines.compactMap { $0.time }.max() ?? 0
        return max(last + 20, 240)
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        isPlaying = true
        lastTick = Date()
        audio?.currentTime = position
        audio?.play()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func pause() {
        isPlaying = false
        audio?.pause()
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = Date()
        if let a = audio {
            position = a.currentTime
            if !a.isPlaying { pause() }
        } else {
            position += now.timeIntervalSince(lastTick)
        }
        lastTick = now
    }

    func seek(to t: TimeInterval) {
        position = max(0, t)
        audio?.currentTime = position
        lastTick = Date()
    }
}
