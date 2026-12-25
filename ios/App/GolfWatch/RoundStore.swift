import Foundation
import WatchConnectivity

/// Holds the round in progress, which is shared live with the iPhone, the course list and the finished
/// rounds the iPhone hasn't confirmed yet.
/// Everything is written to disk on each change, so closing the app loses nothing.
@MainActor
final class RoundStore: NSObject, ObservableObject {
    @Published private(set) var draft: Draft? { didSet { write(draft, "draft.json") } }
    @Published private(set) var outbox: [WatchRound] = [] { didSet { write(outbox, "outbox.json") } }
    @Published private(set) var courses: [Course] = []
    @Published private(set) var saveFailed = false
    @Published var notice: LiveSync.Notice?
    private var sync = LiveSync() { didSet { write(sync, "sync.json") } }
    /// True from when the watch app was last left until the next touch.
    private var away = true
    private var pushTask: Task<Void, Never>?
    private var lastPushed: (live: LiveDoc?, ended: [Ended])?

    private static let coursesURL = URL(string: "https://cryptococktail.github.io/golf-score-tracker/courses.json")!
    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]

    override init() {
        super.init()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let d = read(Draft.self, "draft.json"), d.isValid { draft = d }
        outbox = read([WatchRound].self, "outbox.json") ?? []
        sync = read(LiveSync.self, "sync.json") ?? LiveSync()
        courses = loadCourses()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    // MARK: Rounds

    func start(_ course: Course, _ tee: Tee) { draft = Draft(course: course, tee: tee); notice = nil; pushSoon() }

    /// Every change made on the watch goes through here.
    func edit(_ change: (inout Draft) -> Void) {
        guard var d = draft else { return }
        change(&d)
        draft = d
        away = false
        pushSoon()
    }

    func finish() {
        guard let d = draft, d.doc.complete else { return }
        outbox.append(WatchRound(d.doc))
        // Keep the scorecard if the finished round could not be stored.
        if saveFailed { outbox.removeLast(); return }
        end(d, "saved")
        sendWaiting()
    }

    func discard() { if let d = draft { end(d, "discarded") } }

    private func end(_ d: Draft, _ how: String) {
        sync.end(d.doc, how)
        draft = nil
        var next: Draft?
        sync.takeLive(&next)
        if next != nil { draft = next }
        push()
    }

    var clash: String? { sync.clash(draft) }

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

    // MARK: Live round

    /// Called when the app comes to the front or is left.
    func active(_ on: Bool) {
        if on { sendWaiting(); push(force: true) } else { away = true; push() }
    }

    /// Turning the crown changes the score many times a second, so wait for a short pause.
    private func pushSoon() {
        pushTask?.cancel()
        pushTask = Task { try? await Task.sleep(for: .milliseconds(150)); if !Task.isCancelled { push() } }
    }

    /// Sends the round now if the iPhone is in reach, and leaves a copy that the system delivers when it is.
    private func push(force: Bool = false) {
        pushTask?.cancel()
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated else { return }
        if !force, let l = lastPushed, l.live == draft?.doc, l.ended == sync.ended { return }
        guard let data = try? JSONEncoder().encode(sync.envelope(draft)) else { return }
        lastPushed = (draft?.doc, sync.ended)
        try? session.updateApplicationContext(["live": data])
        guard session.isReachable else { return }
        // The iPhone answers with its own copy, even when only its background part is running.
        session.sendMessage(["live": data], replyHandler: { [weak self] reply in
            let d = reply["live"] as? Data
            Task { @MainActor in self?.received(d) }
        }, errorHandler: { _ in })
    }

    private func received(_ data: Data?) {
        guard let data, let e = try? JSONDecoder().decode(Envelope.self, from: data) else { return }
        var d = draft
        let n = sync.receive(e, draft: &d) { outbox.append(WatchRound($0)) }
        if d?.doc != draft?.doc {
            // Scores that came in while nobody was looking move the watch to the next hole to play.
            if away, d?.doc.id == draft?.doc.id { d?.catchUp() }
            draft = d
        }
        if let n { notice = n; sendWaiting() }
        push()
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
        let d = session.receivedApplicationContext["live"] as? Data
        Task { @MainActor in self.received(d); self.sendWaiting(); self.push(force: true) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in self.push(force: true) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let d = message["live"] as? Data
        Task { @MainActor in self.received(d) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let d = context["live"] as? Data
        Task { @MainActor in self.received(d) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let id = userInfo["ack"] as? String else { return }
        Task { @MainActor in self.confirmed(id) }
    }
}
