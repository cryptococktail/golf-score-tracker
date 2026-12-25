import Foundation
import WatchConnectivity
import Capacitor

/// Receives finished rounds from the Apple Watch and keeps each one in a file until the web page,
/// which owns the round list, says it has saved it. It also passes the round in progress both ways.
/// The system can wake the app in the background for this, when no web page may be running, so the
/// latest copy from each side is kept in a file too. The page and the watch do the merging.
final class WatchInbox: NSObject, WCSessionDelegate {
    static let shared = WatchInbox()
    static let arrived = Notification.Name("WatchInboxArrived")
    static let liveArrived = Notification.Name("WatchInboxLiveArrived")

    private let queue = DispatchQueue(label: "watch-inbox")
    private let importedKey = "watchImportedRounds"
    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("WatchInbox", isDirectory: true)

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func pending() -> [[String: Any]] {
        queue.sync {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == "json" }.compactMap {
                (try? Data(contentsOf: $0)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            }
        }
    }

    /// Remembers the ids, so a round the watch sends twice doesn't return after it was deleted here.
    func markImported(_ ids: [String]) {
        queue.sync {
            var done = UserDefaults.standard.stringArray(forKey: importedKey) ?? []
            for id in ids where valid(id) {
                if !done.contains(id) { done.append(id) }
                try? FileManager.default.removeItem(at: file(id))
            }
            UserDefaults.standard.set(done, forKey: importedKey)
        }
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".json") }

    private func valid(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
    }

    /// True once the round is safely on this phone.
    private func store(_ id: String, _ data: Data) -> Bool {
        queue.sync {
            if (UserDefaults.standard.stringArray(forKey: importedKey) ?? []).contains(id) { return true }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: file(id), options: .atomic)
                return true
            } catch { return false }
        }
    }

    // MARK: Round in progress

    private var fromWatch: URL { folder.appendingPathComponent("watch.live") }
    private var fromPhone: URL { folder.appendingPathComponent("phone.live") }

    /// The watch's latest message, as the JSON text it sent.
    func watchLive() -> String? { queue.sync { (try? Data(contentsOf: fromWatch)).flatMap { String(data: $0, encoding: .utf8) } } }

    func pushLive(_ text: String) {
        let data = Data(text.utf8)
        queue.sync {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: fromPhone, options: .atomic)
        }
        send(data)
    }

    /// Sends now if the watch app is open, and leaves a copy that the watch gets when it next opens.
    private func send(_ data: Data) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let session = WCSession.default
        try? session.updateApplicationContext(["live": data])
        if session.isReachable { session.sendMessage(["live": data], replyHandler: nil, errorHandler: { _ in }) }
    }

    private func resend() { if let data = queue.sync(execute: { try? Data(contentsOf: fromPhone) }) { send(data) } }

    private func revision(_ data: Data) -> Double {
        ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["rev"] as? NSNumber)?.doubleValue ?? 0
    }

    private func receiveLive(_ content: [String: Any]) {
        guard let data = content["live"] as? Data else { return }
        let isNew: Bool = queue.sync {
            // Messages can arrive out of order.
            let rev = revision(data)
            if rev <= 0 || rev <= ((try? Data(contentsOf: fromWatch)).map(revision) ?? 0) { return false }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return (try? data.write(to: fromWatch, options: .atomic)) != nil
        }
        if isNew { NotificationCenter.default.post(name: Self.liveArrived, object: nil) }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { receiveLive(context) }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { receiveLive(message) }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        receiveLive(message)
        replyHandler(queue.sync { (try? Data(contentsOf: fromPhone)).map { ["live": $0] } ?? [:] })
    }

    func sessionReachabilityDidChange(_ session: WCSession) { if session.isReachable { resend() } }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let id = userInfo["id"] as? String, valid(id), let data = userInfo["round"] as? Data, store(id, data) else { return }
        session.transferUserInfo(["ack": id])
        NotificationCenter.default.post(name: Self.arrived, object: nil)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        receiveLive(session.receivedApplicationContext)
        resend()
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}

/// What the web page uses: Capacitor.Plugins.WatchRounds.pending() and .imported({ids}),
/// plus a "watchrounds" window event when a round arrives. For the round in progress: .live() reads the
/// watch's latest message, .push({state}) sends the page's own, and "watchlive" says there is a new one.
@objc(WatchRoundsPlugin)
final class WatchRoundsPlugin: CAPPlugin, CAPBridgedPlugin {
    let identifier = "WatchRoundsPlugin"
    let jsName = "WatchRounds"
    let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "pending", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "imported", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "live", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "push", returnType: CAPPluginReturnPromise)
    ]

    override func load() {
        NotificationCenter.default.addObserver(self, selector: #selector(arrived), name: WatchInbox.arrived, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(liveArrived), name: WatchInbox.liveArrived, object: nil)
    }

    @objc private func liveArrived() {
        DispatchQueue.main.async { self.bridge?.triggerWindowJSEvent(eventName: "watchlive") }
    }

    @objc func live(_ call: CAPPluginCall) { call.resolve(["state": WatchInbox.shared.watchLive() ?? ""]) }

    @objc func push(_ call: CAPPluginCall) {
        guard let state = call.getString("state") else { call.reject("Nothing to send"); return }
        WatchInbox.shared.pushLive(state)
        call.resolve()
    }

    @objc private func arrived() {
        DispatchQueue.main.async { self.bridge?.triggerWindowJSEvent(eventName: "watchrounds") }
    }

    @objc func pending(_ call: CAPPluginCall) {
        // Sent as text so whole and decimal numbers reach the page exactly as the watch wrote them.
        guard let data = try? JSONSerialization.data(withJSONObject: WatchInbox.shared.pending()),
              let text = String(data: data, encoding: .utf8) else { call.reject("Could not read watch rounds"); return }
        call.resolve(["rounds": text])
    }

    @objc func imported(_ call: CAPPluginCall) {
        WatchInbox.shared.markImported((call.getArray("ids") ?? []).compactMap { $0 as? String })
        call.resolve()
    }
}

final class GolfBridgeViewController: CAPBridgeViewController {
    override func capacitorDidLoad() { bridge?.registerPluginInstance(WatchRoundsPlugin()) }
}
