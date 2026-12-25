import Foundation

// Keeps one round the same on the watch and the iPhone while it is being played.
//
// Every score and stat carries the time it was last changed, and the newest change to each one wins.
// So both devices can keep scoring out of reach of each other, and end up equal in whatever order
// messages arrive. The merge rules mirror the "live round" part of index.html. Change both together.

/// What was picked at the start. The iPhone can change it during the round; the watch never does.
struct RoundSetup: Codable, Equatable {
    var courseId: String
    var course: String
    var tee: String
    var rating: Double
    var slope: Int
    var par: [Int]
    var si: [Int]?
    var yards: [Int]?
    /// "front", "back", or nil for 18 holes.
    var nine: String?
    var date: String
    /// Names of the other players. Their scores stay on the iPhone.
    var players: [String] = []
}

/// A round as the two devices exchange it. Times are in milliseconds, which don't fit in the 32-bit
/// Int of older watches.
struct LiveDoc: Codable, Equatable {
    static let fields = 7   // score, putts, drive, penalties, drops, bunker shots, out of bounds

    var id: String
    var created: Int64
    var setup: RoundSetup
    var setupT: Int64 = 0
    /// When the iPhone last changed something only it keeps, such as another player's score.
    var mt: Int64 = 0
    var holes: [Int?] = Array(repeating: nil, count: 18)
    var stats = Array(repeating: HoleStats(), count: 18)
    var t = Array(repeating: Array(repeating: Int64(0), count: LiveDoc.fields), count: 18)

    var isValid: Bool {
        !id.isEmpty && is18(setup.par) && (setup.si == nil || is18(setup.si)) && (setup.yards == nil || is18(setup.yards))
            && holes.count == 18 && holes.allSatisfy { $0 == nil || (1...Draft.maxScore).contains($0!) }
            && stats.count == 18 && t.count == 18 && t.allSatisfy { $0.count == LiveDoc.fields }
    }
    var active: Range<Int> { setup.nine == "front" ? 0..<9 : setup.nine == "back" ? 9..<18 : 0..<18 }
    var scored: Bool { holes.contains { $0 != nil } }
    var complete: Bool { active.allSatisfy { holes[$0] != nil && holes[$0]! >= stats[$0].minScore } }

    /// Watch times are odd and iPhone times are even, so two changes never tie.
    /// A soft change, such as par filled in by moving on, loses to any score that was really entered.
    static func stamp(after old: Int64, soft: Bool = false) -> Int64 {
        let n = soft ? old + 1 : max(Int64(Date().timeIntervalSince1970 * 1000), old + 1)
        return n % 2 == 0 ? n + 1 : n
    }

    /// True when this copy has a change the other one lacks.
    func ahead(of o: LiveDoc) -> Bool {
        mt > o.mt || (0..<18).contains { i in (0..<LiveDoc.fields).contains { t[i][$0] > o.t[i][$0] } }
    }

    /// The same round, also when each device started it on its own while they were out of reach.
    func sameRound(as o: LiveDoc) -> Bool {
        id == o.id || (setup.courseId == o.setup.courseId && setup.date == o.setup.date && abs(created - o.created) < 5 * 3_600_000
            && !zip(holes, o.holes).contains { $0 != nil && $1 != nil && $0 != $1 })
    }

    func merged(with o: LiveDoc) -> LiveDoc {
        var m = self
        if (o.created, o.id) < (created, id) { m.id = o.id; m.created = o.created }
        // The iPhone's setup wins, because only it knows about nine holes and other players.
        let mine = setupT % 2 == 0, theirs = o.setupT % 2 == 0
        if mine == theirs ? o.setupT > setupT : theirs { m.setup = o.setup; m.setupT = o.setupT }
        m.mt = max(mt, o.mt)
        for i in 0..<18 {
            for k in 0..<LiveDoc.fields where o.t[i][k] > t[i][k] {
                m.t[i][k] = o.t[i][k]
                switch k {
                case 0: m.holes[i] = o.holes[i]
                case 1: m.stats[i].p = o.stats[i].p
                case 2: m.stats[i].f = o.stats[i].f
                case 3: m.stats[i].pen = o.stats[i].pen
                case 4: m.stats[i].drop = o.stats[i].drop
                case 5: m.stats[i].sand = o.stats[i].sand
                default: m.stats[i].ob = o.stats[i].ob
                }
            }
        }
        return m
    }
}

/// A round that was saved or cleared, with the scores that device knew about at the time.
struct Ended: Codable, Equatable {
    var id: String
    var how: String   // "saved" or "discarded"
    var t: Int64
    var doc: LiveDoc
}

/// The whole message. Each one replaces the one before it, so a lost message costs nothing.
struct Envelope: Codable, Equatable {
    var rev: Int64
    var live: LiveDoc?
    var ended: [Ended] = []
}

/// The watch's side of the exchange, kept apart from WatchConnectivity so it can be tested on a Mac.
struct LiveSync: Codable {
    private(set) var ended: [Ended] = []
    private var seen: [String] = []
    private(set) var peer: Envelope?
    private var rev: Int64 = 0

    enum Notice: Equatable { case saved, cleared }

    mutating func envelope(_ draft: Draft?) -> Envelope {
        rev = max(Int64(Date().timeIntervalSince1970 * 1000), rev + 1)
        return Envelope(rev: rev, live: draft?.doc, ended: ended)
    }

    mutating func end(_ d: LiveDoc, _ how: String) {
        ended.removeAll { $0.id == d.id }
        ended.append(Ended(id: d.id, how: how, t: Int64(Date().timeIntervalSince1970 * 1000), doc: d))
        while ended.count > 3 { seen.append(ended.removeFirst().id) }
        seen = Array(seen.suffix(50))
    }

    /// `late` gets scores that reached this watch before the iPhone saved the round without them.
    mutating func receive(_ e: Envelope, draft: inout Draft?, late: (LiveDoc) -> Void) -> Notice? {
        // Messages can arrive out of order.
        guard e.rev > peer?.rev ?? 0 else { return nil }
        peer = e
        var notice: Notice?
        for x in e.ended where x.doc.isValid {
            guard let d = draft?.doc else { break }
            if x.how == "saved" {
                guard d.id == x.id || (d.created < x.t && d.sameRound(as: x.doc)) else { continue }
                if d.ahead(of: x.doc) { var m = x.doc.merged(with: d); m.id = x.id; late(m) }
                draft = nil
                notice = .saved
            } else if d.id == x.id, !d.ahead(of: x.doc) {
                draft = nil
                notice = .cleared
            }
        }
        takeLive(&draft)
        return notice
    }

    /// Merges the iPhone's round, or takes it over when nothing is being scored here.
    mutating func takeLive(_ draft: inout Draft?) {
        guard let r = peer?.live, r.isValid, !seen.contains(r.id) else { return }
        if let x = ended.first(where: { $0.id == r.id }) {
            // A round cleared here comes back only if the iPhone had scores this watch never saw.
            guard x.how == "discarded", r.ahead(of: x.doc) else { return }
            ended.removeAll { $0.id == r.id }
        }
        if let d = draft {
            if d.doc.sameRound(as: r) { draft!.take(d.doc.merged(with: r)); return }
            guard !d.doc.scored, r.scored || r.created > d.doc.created else { return }
        }
        draft = Draft(r)
    }

    /// The course of a different round being scored on the iPhone, if any.
    func clash(_ draft: Draft?) -> String? {
        guard let d = draft?.doc, let r = peer?.live, r.scored, !ended.contains(where: { $0.id == r.id }), !d.sameRound(as: r) else { return nil }
        return r.setup.course
    }
}
