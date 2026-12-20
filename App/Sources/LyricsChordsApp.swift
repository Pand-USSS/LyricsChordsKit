import SwiftUI

enum Theme {
    static let accent = Color(red: 0.12, green: 0.84, blue: 0.38)
    static let chord = Color(red: 1.0, green: 0.78, blue: 0.2)
}

@main
struct LyricsChordsApp: App {
    @StateObject private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            LyricsScreen().tabItem { Label("Текст", systemImage: "music.note.list") }
            SearchScreen().tabItem { Label("Поиск", systemImage: "magnifyingglass") }
            SettingsScreen().tabItem { Label("Настройки", systemImage: "gearshape") }
        }
        .tint(Theme.accent)
    }
}
