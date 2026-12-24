import Foundation
import WatchConnectivity

/// Holds the round in progress, the course list and the rounds the iPhone hasn't confirmed yet.
/// Everything is written to disk on each change, so closing the app loses nothing.
@MainActor
final class RoundStore: NSObject, ObservableObject {
    @Published var draft: Draft? { didSet { write(draft, "draft.json") } }
    @Published private(set) var outbox: [WatchRound] = [] { didSet { write(outbox, "outbox.json") } }
    @Published private(set) var courses: [Course] = []
    @Published private(set) var saveFailed = false

    private static let coursesURL = URL(string: "https://cryptococktail.github.io/golf-score-tracker/courses.json")!
    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]

    override init() {
        super.init()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let d = read(Draft.self, "draft.json"), d.isValid { draft = d }
        outbox = read([WatchRound].self, "outbox.json") ?? []
        courses = loadCourses()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    // MARK: Rounds

    func start(_ course: Course, _ tee: Tee) { draft = Draft(course: course, tee: tee) }

    func finish() {
        guard let d = draft, let round = WatchRound(d) else { return }
        outbox.append(round)
        // Keep the scorecard if the finished round could not be stored.
        if saveFailed { outbox.removeLast(); return }
        draft = nil
        sendWaiting()
    }

    /// Queues every unconfirmed round. The system delivers them when the iPhone is in reach, and the
    /// iPhone ignores ones it already has, so sending again is safe.
    func sendWaiting() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let queued = Set(WCSession.default.outstandingUserInfoTransfers.compactMap { $0.userInfo["id"] as? String })
        for r in outbox where !queued.contains(r.id) {
            guard let data = try? JSONEncoder().encode(r) else { continue }
            WCSession.default.transferUserInfo(["id": r.id, "round": data])
        }
    }

    private func confirmed(_ id: String) { outbox.removeAll { $0.id == id } }

    // MARK: Courses

    private func loadCourses() -> [Course] {
        let bundled = Bundle.main.url(forResource: "courses", withExtension: "json")
        for url in [folder.appendingPathComponent("courses.json"), bundled].compactMap({ $0 }) {
            if let data = try? Data(contentsOf: url), let c = parse(data) { return c }
        }
        return []
    }

    private func parse(_ data: Data) -> [Course]? {
        guard let f = try? JSONDecoder().decode(CourseFile.self, from: data), !f.courses.isEmpty else { return nil }
        return f.courses.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    func refreshCourses() async {
        guard let (data, response) = try? await URLSession.shared.data(from: Self.coursesURL),
              (response as? HTTPURLResponse)?.statusCode == 200, let c = parse(data) else { return }
        try? data.write(to: folder.appendingPathComponent("courses.json"), options: .atomic)
        courses = c
    }

    // MARK: Disk

    private func write<T: Encodable>(_ value: T, _ name: String) {
        do {
            try JSONEncoder().encode(value).write(to: folder.appendingPathComponent(name), options: .atomic)
            saveFailed = false
        } catch { saveFailed = true }
    }

    private func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

extension RoundStore: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.sendWaiting() }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let id = userInfo["ack"] as? String else { return }
        Task { @MainActor in self.confirmed(id) }
    }
}
