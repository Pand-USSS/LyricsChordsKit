# LyricsChordsKit

Автономное Swift-ядро для поиска текстов и синхронизированных аккордов. Не зависит от Spotify и не модифицирует сторонние приложения: его можно подключить к собственному SwiftUI-приложению (текущий трек — из Now Playing, из импортированных файлов или вручную).

## Что внутри
| Модуль | Файл |
|---|---|
| LRC / Enhanced LRC: разбор, сериализация, offset, сдвиг | `LRCParser.swift`, `Models.swift` |
| ChordPro / CHO / CRD / TXT / JSON, аккорды над строками, метки времени строк, экспорт в ChordPro | `ChordSheetParser.swift` |
| Аккорды, транспонирование −12…+12, каподастр, упрощение, оценка тональности | `MusicTheory.swift` |
| Аппликатуры: гитара, укулеле, питч-классы пианино, лады баса | `InstrumentDiagrams.swift` |
| Нормализация, транслитерация RU→LAT, нечёткое сравнение, оценка достоверности 0–100 | `TextMatching.swift` |
| Провайдеры LRCLIB, Lyrics.ovh, импорт LRC/TXT; повторы при 429/5xx, ограничитель частоты | `Providers.swift` |
| Кеш (память / диск с лимитом) | `Cache.swift` |
| `SmartLyricsEngine`: кеш → провайдеры → лучший результат; отмена устаревших запросов | `SmartLyricsEngine.swift` |
| Выравнивание аккордов по синхронному тексту, повторяющиеся припевы, таймлайн, запись меток | `Synchronization.swift` |

## Сборка и тесты
Нужен macOS с Xcode 15+ (на Windows Swift-пакет с iOS-платформой не собирается; используйте GitHub Actions — `.github/workflows/test.yml`).
```
swift test
```
**Статус:** код написан без доступа к Swift-тулчейну и ни разу не компилировался и не запускался. Первый `swift test` может выявить опечатки/ошибки компиляции — это ожидаемо, их нужно исправить.

## Использование
```swift
let engine = SmartLyricsEngine(
    providers: [LRCLIBProvider(), LyricsOvhProvider()],
    cache: FileLyricsCache(directory: cacheDir))
if let r = await engine.load(TrackQuery(title: t, artist: a, album: al, duration: d)) {
    let idx = LyricsTracker.currentIndex(in: r.document.lines, at: player.position, offset: userOffset)
}
let sheet = ChordSheetParser.parse(fileText).displayed(transpose: 2, capo: 2, simplify: false)
let synced = ChordAligner.align(sheet: sheet, lyrics: r.document)
let timeline = ChordTimeline(lines: synced, lyrics: r.document)
let current = timeline.currentIndex(at: player.position)
```

## Ограничения
- Genius и Musixmatch не включены: нужны ключи/условия использования, публичного неавторизованного API для текстов нет. Ultimate Guitar, Chordify, Songsterr — открытых API для такой интеграции нет; источники аккордов — только пользовательские файлы и открытые ChordPro-репозитории.
- Время аккордов внутри строки без пословных меток вычисляется линейно (`computed`, не более 6 с на строку) — это оценка, не точная синхронизация. Тип метки (`exact` / `computed` / `manual`) хранится в каждом событии.
- Строки только с аккордами и без меток времени (вступления, проигрыши) не привязываются к времени; их можно записать через `ChordRecorder`.
- Распознавание аккордов по аудио, UI, настройки и редактор не реализованы в этом пакете.
- Аппликации для басовых аккордов (/X), dim, aug, sus на гитаре не генерируются (используйте `simplified`).
- Определение тональности — эвристика по аккордам.

## iOS-приложение (App/)
SwiftUI-приложение поверх ядра. IPA собирается в GitHub Actions (`build-ipa.yml`) без подписи; AltStore Classic / SideStore подписывают его вашим Apple ID при установке.
Локальная сборка на macOS: `brew install xcodegen && cd App && xcodegen generate && open LyricsChords.xcodeproj`.
Ограничения приложения: нет доступа к позиции воспроизведения Spotify (собственные часы или импортированное аудио), нет встроенного редактора и режима «Караоке», один размер шрифта для текста и аккордов, нет настройки «только Wi-Fi».
