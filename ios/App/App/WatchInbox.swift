import Foundation
import WatchConnectivity
import Capacitor

/// Receives finished rounds from the Apple Watch and keeps each one in a file until the web page,
/// which owns the round list, says it has saved it. The system can wake the app in the background
/// to deliver a round, when no web page may be running.
final class WatchInbox: NSObject, WCSessionDelegate {
    static let shared = WatchInbox()
    static let arrived = Notification.Name("WatchInboxArrived")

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

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let id = userInfo["id"] as? String, valid(id), let data = userInfo["round"] as? Data, store(id, data) else { return }
        session.transferUserInfo(["ack": id])
        NotificationCenter.default.post(name: Self.arrived, object: nil)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}

/// What the web page uses: Capacitor.Plugins.WatchRounds.pending() and .imported({ids}),
/// plus a "watchrounds" window event when a round arrives.
@objc(WatchRoundsPlugin)
final class WatchRoundsPlugin: CAPPlugin, CAPBridgedPlugin {
    let identifier = "WatchRoundsPlugin"
    let jsName = "WatchRounds"
    let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "pending", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "imported", returnType: CAPPluginReturnPromise)
    ]

    override func load() {
        NotificationCenter.default.addObserver(self, selector: #selector(arrived), name: WatchInbox.arrived, object: nil)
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
