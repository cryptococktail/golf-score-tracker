import SwiftUI

@main
struct GolfWatchApp: App {
    @StateObject private var store = RoundStore()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if store.draft != nil { ScoringView() } else { CourseList() }
            }
            .environmentObject(store)
            .tint(.fairway)
            .task { await store.refreshCourses() }
            .onChange(of: phase) { _, now in if now == .active { store.sendWaiting() } }
        }
    }
}

extension Color {
    static let fairway = Color(red: 0.24, green: 0.72, blue: 0.46)
    static let flag = Color(red: 1, green: 0.82, blue: 0.12)
}
