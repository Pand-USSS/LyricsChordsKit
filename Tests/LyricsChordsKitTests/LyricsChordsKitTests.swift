import XCTest
@testable import LyricsChordsKit

final class ParserTests: XCTestCase {
    func testLRCBasicOffsetAndMultiStamp() {
        let d = LRCParser.parse("[ar:Test Artist]\n[offset:500]\n[00:12.00]Hello\n[00:15.50][01:00.00]World")
        XCTAssertEqual(d.metadata["ar"], "Test Artist")
        XCTAssertEqual(d.lines.map { $0.text }, ["Hello", "World", "World"])
        XCTAssertEqual(d.lines[0].time!, 11.5, accuracy: 0.001)
        XCTAssertEqual(d.lines[1].time!, 15.0, accuracy: 0.001)
        XCTAssertEqual(d.lines[2].time!, 59.5, accuracy: 0.001)
        XCTAssertEqual(d.syncQuality, .line)
    }

    func testEnhancedLRC() {
        let d = LRCParser.parse("[00:10.00]<00:10.00>Hello <00:10.50>world")
        XCTAssertEqual(d.lines[0].text, "Hello world")
        XCTAssertEqual(d.lines[0].words.map { $0.text }, ["Hello", "world"])
        XCTAssertEqual(d.lines[0].words[1].time, 10.5, accuracy: 0.001)
        XCTAssertEqual(d.syncQuality, .word)
    }

    func testUnsyncedAndRoundTrip() {
        XCTAssertEqual(LRCParser.parse("Just text\nmore").syncQuality, .none)
        let d = LRCParser.parse("[00:01.00]a\n[00:02.50]b")
        XCTAssertEqual(LRCParser.parse(LRCParser.serialize(d)).lines, d.lines)
    }

    func testChordPro() {
        let s = ChordSheetParser.parse("{title: Тест}\n{key: Am}\n{capo: 2}\n[Am]Тихо гаснет [F]свет вдали\n[C]Мы остались [G]здесь одни")
        XCTAssertEqual(s.title, "Тест"); XCTAssertEqual(s.key, "Am"); XCTAssertEqual(s.capo, 2)
        XCTAssertEqual(s.lines.count, 2)
        XCTAssertEqual(s.lines[0].text, "Тихо гаснет свет вдали")
        XCTAssertEqual(s.lines[0].chords, [ChordPlacement(chord: "Am", charIndex: 0), ChordPlacement(chord: "F", charIndex: 12)])
    }

    func testChordProLineTimestamp() {
        let s = ChordSheetParser.parseChordPro("[00:12.50][Am]Hello [G]world")
        XCTAssertEqual(s.lines[0].time!, 12.5, accuracy: 0.001)
        XCTAssertEqual(s.lines[0].timeKind, .exact)
        XCTAssertEqual(s.lines[0].chords.count, 2)
    }

    func testChordsOverLyrics() {
        let chordLine = "Am" + String(repeating: " ", count: 7) + "F"
        let s = ChordSheetParser.parse("\(chordLine)\nТихо гаснет свет\n\nC        G\nМы остались")
        XCTAssertEqual(s.lines.count, 3)
        XCTAssertEqual(s.lines[0].text, "Тихо гаснет свет")
        XCTAssertEqual(s.lines[0].chords.map { $0.charIndex }, [0, 9])
        XCTAssertEqual(s.lines[2].chords.map { $0.chord }, ["C", "G"])
    }

    func testChordProWriterRoundTrip() {
        let s = ChordSheetParser.parseChordPro("[Am]Hello [F]world")
        XCTAssertEqual(ChordProWriter.write(s), "[Am]Hello [F]world")
    }
}

final class TheoryTests: XCTestCase {
    func testTranspose() {
        XCTAssertEqual(Chord("Am")!.transposed(by: 2).name, "Bm")
        XCTAssertEqual(Chord("C#m")!.transposed(by: -1).name, "Cm")
        XCTAssertEqual(Chord("F")!.transposed(by: 3, preferFlats: true).name, "Ab")
        XCTAssertEqual(Chord("G/B")!.transposed(by: 2).name, "A/C#")
        XCTAssertEqual(Chord("C")!.transposed(by: -1).name, "B")
        XCTAssertEqual(Chord.transposeSymbol("N.C.", by: 5), "N.C.")
    }

    func testParseRejectsWords() {
        XCTAssertNil(Chord("Hello")); XCTAssertNil(Chord("Bad"))
        XCTAssertNotNil(Chord("F#m7b5")); XCTAssertNotNil(Chord("Cmaj7/E"))
    }

    func testCapoAndSimplify() {
        XCTAssertEqual(Chord("Am")!.withCapo(2).name, "Gm")
        XCTAssertEqual(Chord("Cmaj7/E")!.simplified.name, "C")
        XCTAssertEqual(Chord("Am7")!.simplified.name, "Am")
        XCTAssertEqual(Chord("Bdim7")!.simplified.name, "Bdim")
    }

    func testKeyEstimate() {
        let k = MusicTheory.estimateKey(from: ["Am", "F", "C", "G", "Am"].compactMap { Chord($0) })!
        XCTAssertEqual(k.tonic, 9); XCTAssertTrue(k.minor)
        let k2 = MusicTheory.estimateKey(from: ["C", "F", "G", "C"].compactMap { Chord($0) })!
        XCTAssertEqual(k2.tonic, 0); XCTAssertFalse(k2.minor)
    }

    func testSheetTransposeAndCapo() {
        let s = ChordSheetParser.parse("{key: Am}\n[Am]a [F]b [C]c [G]d")
        let t = s.transposed(by: 3)
        XCTAssertEqual(t.lines[0].chords.map { $0.chord }, ["Cm", "Ab", "Eb", "Bb"])
        XCTAssertEqual(t.key, "Cm")
        let c = s.displayed(transpose: 0, capo: 2, simplify: false)
        XCTAssertEqual(c.lines[0].chords.map { $0.chord }, ["Gm", "Eb", "Bb", "F"])
        XCTAssertEqual(c.key, "Am")
    }

    func testDiagrams() {
        XCTAssertEqual(InstrumentDiagrams.guitar(Chord("C")!).first?.frets, [-1, 3, 2, 0, 1, 0])
        XCTAssertTrue(InstrumentDiagrams.guitar(Chord("F")!).map { $0.frets }.contains([1, 3, 3, 2, 1, 1]))
        XCTAssertTrue(InstrumentDiagrams.guitar(Chord("Bm")!).map { $0.frets }.contains([-1, 2, 4, 4, 3, 2]))
        XCTAssertEqual(InstrumentDiagrams.pianoPitchClasses(Chord("C")!).sorted(), [0, 4, 7])
        XCTAssertEqual(InstrumentDiagrams.pianoPitchClasses(Chord("Am")!).sorted(), [0, 4, 9])
        XCTAssertEqual(InstrumentDiagrams.ukulele(Chord("C")!).first?.frets, [0, 0, 0, 3])
    }
}

final class MatchingTests: XCTestCase {
    func testNormalizeAndTranslit() {
        XCTAssertGreaterThanOrEqual(TextMatching.similarity("Привет, мир!", "привет мир"), 0.99)
        XCTAssertGreaterThanOrEqual(TextMatching.similarity("Privet mir", "Привет мир"), 0.9)
        XCTAssertLessThan(TextMatching.similarity("Hello", "Goodbye"), 0.5)
    }

    func testBaseTitleAndFlags() {
        XCTAssertEqual(TextMatching.baseTitle("Song (feat. X) - Remastered 2011"), "Song")
        XCTAssertTrue(TextMatching.versionFlags("Song (Live at Wembley)").contains("live"))
        XCTAssertTrue(TextMatching.versionFlags("Live and Let Die").isEmpty)
    }

    func testConfidence() {
        let q = TrackQuery(title: "Song", artist: "Band", duration: 200)
        let exact = LyricsCandidate(title: "Song", artist: "Band", duration: 201, synced: "[00:01.00]x", source: "t")
        let live = LyricsCandidate(title: "Song (Live)", artist: "Band", duration: 260, synced: "[00:01.00]x", source: "t")
        let other = LyricsCandidate(title: "Another", artist: "Someone", duration: 100, plain: "x", source: "t")
        XCTAssertGreaterThanOrEqual(ConfidenceScorer.score(query: q, candidate: exact), 90)
        XCTAssertLessThan(ConfidenceScorer.score(query: q, candidate: live), 70)
        XCTAssertLessThan(ConfidenceScorer.score(query: q, candidate: other), 40)
    }
}

final class SyncTests: XCTestCase {
    let lyrics = LRCParser.parse("[00:10.00]Тихо гаснет свет вдали\n[00:14.00]Мы остались здесь одни\n[00:20.00]Тихо гаснет свет вдали")
    let sheet = ChordSheetParser.parse("[Am]Тихо гаснет [F]свет вдали\n[C]Мы остались [G]здесь одни")

    func testTracker() {
        let l = lyrics.lines
        XCTAssertNil(LyricsTracker.currentIndex(in: l, at: 5))
        XCTAssertEqual(LyricsTracker.currentIndex(in: l, at: 10), 0)
        XCTAssertEqual(LyricsTracker.currentIndex(in: l, at: 13.99), 0)
        XCTAssertEqual(LyricsTracker.currentIndex(in: l, at: 30), 2)
        XCTAssertEqual(LyricsTracker.currentIndex(in: l, at: 13.5, offset: 1.0), 1)
    }

    func testAlignmentReusesRepeatedChorus() {
        let a = ChordAligner.align(sheet: sheet, lyrics: lyrics)
        XCTAssertEqual(a.count, 3)
        XCTAssertEqual(a[0].chords.map { $0.chord }, ["Am", "F"])
        XCTAssertEqual(a[1].chords.map { $0.chord }, ["C", "G"])
        XCTAssertEqual(a[2].chords.map { $0.chord }, ["Am", "F"])
        XCTAssertEqual(a[2].time, 20)
        XCTAssertEqual(a[2].timeKind, .computed)
    }

    func testTimeline() {
        let tl = ChordTimeline(lines: ChordAligner.align(sheet: sheet, lyrics: lyrics), lyrics: lyrics)
        XCTAssertEqual(tl.events.count, 6)
        XCTAssertEqual(tl.events.map { $0.time }, tl.events.map { $0.time }.sorted())
        XCTAssertNil(tl.currentIndex(at: 5))
        XCTAssertEqual(tl.events[tl.currentIndex(at: 11.9)!].chord, "Am")
        XCTAssertEqual(tl.events[tl.currentIndex(at: 12.5)!].chord, "F")
        XCTAssertEqual(tl.events[tl.nextIndex(at: 11.9)!].chord, "F")
        XCTAssertEqual(tl.events[tl.currentIndex(at: 0, offset: 10)!].chord, "Am")
        XCTAssertTrue(tl.isInstrumentalGap(at: 0, gap: 5))
    }

    func testWordTimingsUsedWhenPresent() {
        let l = LRCParser.parse("[00:10.00]<00:10.00>Hello <00:12.00>world")
        let s = ChordSheetParser.parse("[Am]Hello [G]world")
        let tl = ChordTimeline(lines: ChordAligner.align(sheet: s, lyrics: l), lyrics: l)
        XCTAssertEqual(tl.events.map { $0.time }, [10, 12])
        XCTAssertEqual(tl.events[1].kind, .exact)
    }

    func testRecorder() {
        var r = ChordRecorder()
        r.tap(chord: "C", at: 1); r.tap(chord: "G", at: 3.5); r.tap(chord: "X", at: 4); r.undo()
        XCTAssertEqual(r.timeline.events.map { $0.chord }, ["C", "G"])
        XCTAssertEqual(r.timeline.events[0].kind, .manual)
    }
}

private struct MockProvider: LyricsProvider {
    let id: String
    let result: Result<[LyricsCandidate], Error>
    func search(_ query: TrackQuery) async throws -> [LyricsCandidate] { try result.get() }
}

final class EngineTests: XCTestCase {
    let q = TrackQuery(title: "Song", artist: "Band", duration: 200)

    func testFallbackAfterFailingProviderAndCache() async {
        let good = LyricsCandidate(title: "Song", artist: "Band", duration: 200, synced: "[00:01.00]a\n[00:02.00]b", source: "mock2")
        let cache = MemoryLyricsCache()
        let engine = SmartLyricsEngine(providers: [
            MockProvider(id: "mock1", result: .failure(ProviderError.rateLimited)),
            MockProvider(id: "mock2", result: .success([good]))
        ], cache: cache)
        let r = await engine.load(q)
        XCTAssertEqual(r?.source, "mock2")
        XCTAssertEqual(r?.document.syncQuality, .line)
        XCTAssertGreaterThanOrEqual(r?.confidence ?? 0, 85)
        let diag = await engine.diagnostics
        XCTAssertEqual(diag.count, 1)
        XCTAssertNotNil(cache.get(CacheKey.make(q)))
    }

    func testPrefersSyncedAndRejectsWrongSong() async {
        let plain = LyricsCandidate(title: "Song", artist: "Band", duration: 200, plain: "a\nb", source: "p")
        let synced = LyricsCandidate(title: "Song", artist: "Band", duration: 200, synced: "[00:01.00]a", source: "s")
        let wrong = LyricsCandidate(title: "Zzz", artist: "Nobody", duration: 50, synced: "[00:01.00]a", source: "w")
        let e1 = SmartLyricsEngine(providers: [MockProvider(id: "a", result: .success([plain, synced]))])
        let r1 = await e1.load(q)
        XCTAssertEqual(r1?.source, "s")
        let e2 = SmartLyricsEngine(providers: [MockProvider(id: "b", result: .success([wrong]))])
        let r2 = await e2.load(q)
        XCTAssertNil(r2)
    }

    func testFileCacheEvicts() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = FileLyricsCache(directory: dir, maxEntries: 2)
        let r = LyricsResult(document: LRCParser.parse("a"), source: "t", confidence: 90, matchedTitle: "t", matchedArtist: "a")
        c.set(r, for: "k1"); c.set(r, for: "k2"); c.set(r, for: "k3")
        let count = (try? FileManager.default.contentsOfDirectory(atPath: dir.path).count) ?? -1
        XCTAssertEqual(count, 2)
        c.clear()
        XCTAssertNil(c.get("k3"))
    }
}
