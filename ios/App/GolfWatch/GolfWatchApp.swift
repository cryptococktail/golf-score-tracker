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
            .alert(store.notice == .saved ? "Round saved on your iPhone" : "Round cleared on your iPhone",
                   isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) { Button("OK") {} }
            .task { await store.refreshCourses() }
            .onChange(of: phase) { _, now in store.active(now == .active) }
        }
    }
}

extension Color {
    static let fairway = Color(red: 0.24, green: 0.72, blue: 0.46)
    static let flag = Color(red: 1, green: 0.82, blue: 0.12)
}
