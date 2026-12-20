import SwiftUI
import UniformTypeIdentifiers
import LyricsChordsKit

// MARK: - Поиск и импорт

struct SearchScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var importing = false
    @State private var kind: ImportKind = .lyrics

    enum ImportKind { case lyrics, chords, audio }

    var body: some View {
        NavigationStack {
            Form {
                Section("Трек") {
                    TextField("Название", text: $model.title)
                    TextField("Исполнитель", text: $model.artist)
                    TextField("Альбом (необязательно)", text: $model.album)
                    TextField("Длительность, сек (необязательно)", text: $model.durationText)
                        .keyboardType(.numberPad)
                    Button {
                        model.search()
                    } label: {
                        if model.isLoading { ProgressView() } else { Text("Найти текст") }
                    }
                }
                Section("Статус") {
                    Text(model.status)
                    Text(model.syncSummary).font(.footnote).foregroundColor(.secondary)
                }
                Section("Импорт файлов") {
                    Button("Текст (LRC / TXT)") { kind = .lyrics; importing = true }
                    Button("Аккорды (ChordPro / CHO / CRD / TXT / JSON)") { kind = .chords; importing = true }
                    Button("Аудиофайл для воспроизведения в приложении") { kind = .audio; importing = true }
                }
                Section {
                    Text("Приложение не может читать позицию воспроизведения Spotify. Запустите песню в Spotify и в этом приложении одновременно, затем подстройте сдвиг на вкладке «Текст». Либо импортируйте свой аудиофайл — тогда позиция точная.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .navigationTitle("Поиск")
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
                guard case .success(let url) = result else { return }
                switch kind {
                case .lyrics: model.importLyrics(url: url)
                case .chords: model.importChords(url: url)
                case .audio: model.importAudio(url: url)
                }
            }
        }
    }
}

// MARK: - Экран текста и аккордов

struct LyricsScreen: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("mode") private var mode = 0
    @AppStorage("textSize") private var textSize = 20.0
    @AppStorage("offset") private var offset = 0.0
    @AppStorage("autoScroll") private var autoScroll = true
    @AppStorage("transpose") private var transpose = 0
    @AppStorage("capo") private var capo = 0
    @AppStorage("simplify") private var simplify = false
    @AppStorage("instrument") private var instrument = "acoustic"
    @AppStorage("keepAwake") private var keepAwake = true
    @AppStorage("haptics") private var haptics = true

    private let modes = ["Текст", "+Аккорды", "Аккорды", "Музыкант"]

    var body: some View {
        let lines = model.displayLines
        let cur = currentLine(lines)
        let ev = model.currentEvent(offset: offset)
        NavigationStack {
            VStack(spacing: 0) {
                header(ev: ev)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if lines.isEmpty {
                                Text("Нет данных. На вкладке «Поиск» найдите текст или импортируйте файлы.")
                                    .foregroundColor(.secondary)
                            }
                            ForEach(lines) { line in
                                row(line, isCurrent: line.id == cur, ev: ev)
                                    .id(line.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if let t = line.time { model.seek(to: t - offset) }
                                    }
                            }
                        }
                        .padding()
                    }
                    .onChange(of: cur) { new in
                        if autoScroll, let new = new {
                            withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(new, anchor: .center) }
                        }
                    }
                }
                transport
            }
            .navigationTitle(model.title.isEmpty ? "Lyrics & Chords" : model.title)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { applyAwake() }
            .onChange(of: mode) { _ in applyAwake() }
            .onChange(of: keepAwake) { _ in applyAwake() }
            .onChange(of: ev?.idx) { _ in
                if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }

    private func applyAwake() { UIApplication.shared.isIdleTimerDisabled = keepAwake && mode == 3 }

    private func currentLine(_ lines: [DisplayLine]) -> Int? {
        let x = model.position + offset
        var res: Int?
        for l in lines {
            guard let t = l.time else { continue }
            if t <= x { res = l.id } else { break }
        }
        return res
    }

    private func shown(_ s: String?) -> String {
        guard let s = s else { return "—" }
        return model.display(s, transpose: transpose, capo: capo, simplify: simplify)
    }

    // Шапка

    @ViewBuilder private func header(ev: CurrentChord?) -> some View {
        VStack(spacing: 8) {
            Picker("Режим", selection: $mode) {
                ForEach(0..<modes.count, id: \.self) { Text(modes[$0]).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(model.syncSummary).font(.caption).foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if mode >= 1 {
                HStack(spacing: 12) {
                    pill("Сейчас", shown(ev?.chord), highlight: true)
                    pill("Далее", shown(model.nextChord(offset: offset)), highlight: false)
                    Spacer()
                    if let k = model.keyLabel(transpose: transpose) {
                        Text("Тональность: \(k)").font(.caption)
                    }
                }
            }
            if mode == 3 { musicianPanel(ev: ev) }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func pill(_ title: String, _ value: String, highlight: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(value).font(.headline).foregroundColor(highlight ? Theme.chord : .white)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Color.white.opacity(0.08))
        .clipShape(Capsule())
    }

    @ViewBuilder private func musicianPanel(ev: CurrentChord?) -> some View {
        let sign = transpose > 0 ? "+" : ""
        VStack(alignment: .leading, spacing: 6) {
            Stepper("Транспонирование: \(sign)\(transpose)", value: $transpose, in: -12...12)
            Stepper("Каподастр: \(capo)", value: $capo, in: 0...12)
            Toggle("Упростить аккорды", isOn: $simplify)
            Picker("Инструмент", selection: $instrument) {
                Text("Акустика").tag("acoustic")
                Text("Электро").tag("electric")
                Text("Бас").tag("bass")
                Text("Укулеле").tag("ukulele")
                Text("Пианино").tag("piano")
            }
            .pickerStyle(.menu)
            HStack(alignment: .top, spacing: 16) {
                diagramBox("Сейчас", ev?.chord)
                diagramBox("Далее", model.nextChord(offset: offset))
            }
        }
        .font(.subheadline)
    }

    private func diagramBox(_ title: String, _ sym: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title): \(shown(sym))").font(.caption.bold())
            Text(diagram(sym)).font(.system(size: 12, design: .monospaced)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func diagram(_ sym: String?) -> String {
        guard let sym = sym else { return "—" }
        let shapeName = model.display(sym, transpose: transpose, capo: capo, simplify: simplify)
        let soundName = model.display(sym, transpose: transpose, capo: 0, simplify: simplify)
        func fmt(_ f: [Int]) -> String { f.map { $0 < 0 ? "x" : String($0) }.joined(separator: " ") }
        switch instrument {
        case "ukulele":
            guard let c = Chord(shapeName) else { return "—" }
            let s = InstrumentDiagrams.ukulele(c)
            return s.isEmpty ? "нет аппликатуры" : "G C E A\n" + s.prefix(2).map { fmt($0.frets) }.joined(separator: "\n")
        case "piano":
            guard let c = Chord(soundName) else { return "—" }
            return InstrumentDiagrams.pianoPitchClasses(c)
                .map { MusicTheory.noteName($0, flats: c.rootUsesFlat) }.joined(separator: " – ")
        case "bass":
            guard let c = Chord(soundName) else { return "—" }
            let b = InstrumentDiagrams.bassRootFrets(c)
            return "корень: E-стр. \(b.e) лад, A-стр. \(b.a) лад"
        default:
            guard let c = Chord(shapeName) else { return "—" }
            let s = InstrumentDiagrams.guitar(c)
            return s.isEmpty ? "нет аппликатуры (упростите)" : "E A D G B e\n" + s.prefix(2).map { fmt($0.frets) }.joined(separator: "\n")
        }
    }

    // Строки

    private func chordAttributed(_ line: DisplayLine, active: Int?) -> AttributedString {
        var out = AttributedString("")
        var col = 0
        for (i, p) in line.chords.enumerated() {
            let name = model.display(p.chord, transpose: transpose, capo: capo, simplify: simplify)
            let target = max(p.charIndex, col == 0 ? 0 : col + 1)
            if target > col {
                out += AttributedString(String(repeating: " ", count: target - col))
                col = target
            }
            var a = AttributedString(name)
            if i == active {
                a.foregroundColor = Color.black
                a.backgroundColor = Theme.chord
            } else {
                a.foregroundColor = Theme.chord
            }
            out += a
            col += name.count
        }
        return out
    }

    @ViewBuilder private func row(_ line: DisplayLine, isCurrent: Bool, ev: CurrentChord?) -> some View {
        let size = mode == 3 ? textSize * 1.25 : textSize
        let hasChords = !line.chords.isEmpty
        let color: Color = isCurrent ? .white : Color.white.opacity(0.45)
        let active: Int? = (ev != nil && ev!.lineIndex == line.id) ? ev!.ordinal : nil
        if mode == 0 || (!hasChords && mode != 2) {
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(size: size, weight: isCurrent ? .bold : .regular))
                .foregroundColor(color)
        } else if mode == 2 {
            if hasChords {
                Text(chordAttributed(line, active: active))
                    .font(.system(size: size, weight: .semibold, design: .monospaced))
                    .opacity(isCurrent ? 1 : 0.6)
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chordAttributed(line, active: active))
                        .font(.system(size: size, weight: .semibold, design: .monospaced))
                        .fixedSize()
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(.system(size: size, weight: isCurrent ? .bold : .regular, design: .monospaced))
                        .foregroundColor(color)
                        .fixedSize()
                }
            }
        }
    }

    // Управление воспроизведением

    private var transport: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Button { model.togglePlay() } label: {
                    Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 36))
                }
                Slider(value: Binding(get: { min(model.position, model.sliderMax) }, set: { model.seek(to: $0) }),
                       in: 0...model.sliderMax)
                Text(timeString(model.position)).font(.system(.caption, design: .monospaced))
            }
            HStack {
                Button("−0.5 с") { offset -= 0.5 }
                Spacer()
                Text(String(format: "сдвиг синхронизации %+.1f с", offset)).font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("+0.5 с") { offset += 0.5 }
            }
            .font(.subheadline)
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(Color.white.opacity(0.06))
    }

    private func timeString(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Настройки

struct SettingsScreen: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("useLRCLIB") private var useLRCLIB = true
    @AppStorage("useOvh") private var useOvh = true
    @AppStorage("textSize") private var textSize = 20.0
    @AppStorage("offset") private var offset = 0.0
    @AppStorage("autoScroll") private var autoScroll = true
    @AppStorage("keepAwake") private var keepAwake = true
    @AppStorage("haptics") private var haptics = true
    @State private var diag: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section("Источники текстов (по приоритету)") {
                    Toggle("LRCLIB (синхронизированные тексты)", isOn: $useLRCLIB)
                    Toggle("Lyrics.ovh (обычный текст)", isOn: $useOvh)
                }
                Section("Отображение") {
                    HStack {
                        Text("Размер текста")
                        Slider(value: $textSize, in: 14...36, step: 1)
                        Text("\(Int(textSize))")
                    }
                    Toggle("Автопрокрутка", isOn: $autoScroll)
                    Toggle("Не выключать экран в режиме музыканта", isOn: $keepAwake)
                    Toggle("Тактильная отдача при смене аккорда", isOn: $haptics)
                    Stepper(String(format: "Сдвиг синхронизации: %+.1f с", offset), value: $offset, in: -10...10, step: 0.1)
                }
                Section("Кеш") {
                    Button("Очистить кеш текстов", role: .destructive) { model.clearCache() }
                }
                Section("Диагностика") {
                    Button("Показать ошибки источников") {
                        Task { diag = await model.engine.diagnostics }
                    }
                    if diag.isEmpty {
                        Text("Нет записей").foregroundColor(.secondary)
                    } else {
                        ForEach(diag, id: \.self) { Text($0).font(.caption) }
                    }
                }
            }
            .navigationTitle("Настройки")
            .onChange(of: useLRCLIB) { _ in model.rebuildEngine() }
            .onChange(of: useOvh) { _ in model.rebuildEngine() }
        }
    }
}
