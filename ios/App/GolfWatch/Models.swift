import Foundation

// The scoring rules here mirror index.html (used, minScore, setH and the stat buttons).
// Change both together.

struct Tee: Codable, Hashable {
    var name: String
    var rating: Double
    var slope: Int
    var yards: [Int]?
    var par: [Int]?
    var si: [Int]?
}

struct Course: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var location: String?
    var par: [Int]?
    var si: [Int]?
    var tees: [Tee]

    /// Courses without a hole-by-hole par can only take a total score, which is done on the iPhone.
    func canScore(_ tee: Tee) -> Bool { is18(tee.par) || is18(par) }
    var canScore: Bool { tees.contains(where: canScore) }
}

func is18(_ a: [Int]?) -> Bool { a?.count == 18 && a!.allSatisfy { $0 > 0 } }

struct CourseFile: Decodable {
    var courses: [Course]

    private enum Keys: String, CodingKey { case courses }
    private struct Lenient: Decodable {
        var course: Course?
        init(from decoder: Decoder) throws { course = try? Course(from: decoder) }
    }

    // One malformed course must not hide the others.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        courses = try c.decode([Lenient].self, forKey: .courses).compactMap(\.course)
    }
}

/// Field names match the `stats` entries that index.html stores.
struct HoleStats: Codable, Hashable {
    var p: Int?
    var f: String?
    var pen = 0
    var drop = 0
    var sand = 0
    var ob = 0

    var used: Int { (p ?? 0) + sand + pen + ob }
    var minScore: Int { max(1, used + 1, drop) }
}

extension HoleStats {
    // Rounds stored by earlier versions have no out of bounds count.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func count(_ k: CodingKeys) throws -> Int { min(99, max(0, try c.decodeIfPresent(Int.self, forKey: k) ?? 0)) }
        p = try c.decodeIfPresent(Int.self, forKey: .p).map { min(99, max(0, $0)) }
        f = try c.decodeIfPresent(String.self, forKey: .f)
        pen = try count(.pen); drop = try count(.drop); sand = try count(.sand); ob = try count(.ob)
    }
}

enum Stat: Int { case putts = 1, penalty = 3, drop, sand, ob }   // positions in LiveDoc.t

/// A round in progress, kept on the watch until it is saved.
struct Draft: Codable {
    static let maxScore = 15

    private(set) var doc: LiveDoc
    var current: Int

    var par: [Int] { doc.setup.par }
    var si: [Int]? { doc.setup.si }
    var yards: [Int]? { doc.setup.yards }
    var course: String { doc.setup.course }
    var tee: String { doc.setup.tee }
    var holes: [Int?] { doc.holes }
    var stats: [HoleStats] { doc.stats }
    var active: Range<Int> { doc.active }
    var nineName: String? { doc.setup.nine.map { $0 == "back" ? "Back 9" : "Front 9" } }

    init?(course c: Course, tee t: Tee, date: Date = Date()) {
        guard let par = is18(t.par) ? t.par : (is18(c.par) ? c.par : nil) else { return nil }
        let setup = RoundSetup(courseId: c.id, course: c.name, tee: t.name, rating: t.rating, slope: t.slope, par: par,
                               si: is18(t.si) ? t.si : (is18(c.si) ? c.si : nil), yards: is18(t.yards) ? t.yards : nil, date: Draft.day(date))
        doc = LiveDoc(id: "w" + UUID().uuidString.lowercased(), created: Int64(date.timeIntervalSince1970 * 1000),
                      setup: setup, setupT: LiveDoc.stamp(after: 0))
        current = 0
    }

    init(_ d: LiveDoc) { doc = d; current = 0; current = firstEmpty ?? d.active.lowerBound }

    static func day(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    var isValid: Bool { doc.isValid && active.contains(current) }
    private var scores: [(Int, Int)] { active.compactMap { i in holes[i].map { ($0, par[i]) } } }
    var played: Int { scores.count }
    var firstEmpty: Int? { active.first { holes[$0] == nil } }
    /// A hole whose putts and penalties no longer fit its score, after both devices changed it.
    var firstMisfit: Int? { active.first { holes[$0] != nil && holes[$0]! < stats[$0].minScore } }
    var gross: Int { scores.reduce(0) { sum, h in sum + h.0 } }
    var toPar: Int { scores.reduce(0) { sum, h in sum + h.0 - h.1 } }
    var putts: Int { active.compactMap { stats[$0].p }.reduce(0, +) }
    var toParText: String { toPar == 0 ? "E" : toPar > 0 ? "+\(toPar)" : "\(toPar)" }

    private mutating func mark(_ i: Int, _ k: Int, soft: Bool = false) { doc.t[i][k] = LiveDoc.stamp(after: doc.t[i][k], soft: soft) }

    /// Fills in par without claiming it was entered, so a score from the iPhone still replaces it.
    private mutating func fillPar(_ i: Int) {
        guard doc.holes[i] == nil else { return }
        doc.holes[i] = max(par[i], stats[i].minScore)
        mark(i, 0, soft: true)
    }

    /// Returns a message when the score can't go that low.
    @discardableResult
    mutating func setScore(_ value: Int, hole i: Int) -> String? {
        let v = min(Draft.maxScore, value), lo = stats[i].minScore
        if v < lo { return lo == 1 ? nil : "The putts, bunker shots, penalties, out of bounds and drops here need a score of at least \(lo)." }
        doc.holes[i] = v
        mark(i, 0)
        return nil
    }

    /// Returns a message when the score has no room for another one.
    mutating func bump(_ stat: Stat, by d: Int, hole i: Int) -> String? {
        var s = stats[i]
        switch stat {
        case .putts: s.p = max(0, (s.p ?? 0) + d)
        case .sand: s.sand = max(0, s.sand + d)
        case .penalty: s.pen = max(0, s.pen + d)
        case .drop: s.drop = max(0, s.drop + d)
        case .ob: s.ob = max(0, s.ob + d)
        }
        if d > 0 {
            fillPar(i)
            let score = holes[i]!
            let need = stat == .drop ? s.drop : s.used + 1
            if need > score { return "A score of \(score) has no room for that. Raise the score to \(need) first." }
        }
        guard s != stats[i] else { return nil }
        doc.stats[i] = s
        mark(i, stat.rawValue)
        return nil
    }

    mutating func setDrive(_ f: String?, hole i: Int) { doc.stats[i].f = f; mark(i, 2) }

    /// Moving on from an unscored hole records par, as the iPhone app's Next button does.
    mutating func next() {
        fillPar(current)
        if current < active.upperBound - 1 { current += 1 }
    }

    mutating func take(_ d: LiveDoc) {
        doc = d
        if !active.contains(current) { current = firstEmpty ?? active.lowerBound }
    }

    /// Goes to the next hole to score, when the current one was scored on the iPhone.
    mutating func catchUp() { if holes[current] != nil, let e = firstEmpty { current = e } }
}

extension Draft {
    private enum Keys: String, CodingKey { case doc, current, date, courseId, course, tee, rating, slope, par, si, yards, holes, stats }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        current = try c.decode(Int.self, forKey: .current)
        if let d = try c.decodeIfPresent(LiveDoc.self, forKey: .doc) { doc = d; return }
        // A round in progress from the version before live sync.
        let setup = RoundSetup(courseId: try c.decode(String.self, forKey: .courseId), course: try c.decode(String.self, forKey: .course),
                               tee: try c.decode(String.self, forKey: .tee), rating: try c.decode(Double.self, forKey: .rating),
                               slope: try c.decode(Int.self, forKey: .slope), par: try c.decode([Int].self, forKey: .par),
                               si: try c.decodeIfPresent([Int].self, forKey: .si), yards: try c.decodeIfPresent([Int].self, forKey: .yards),
                               date: try c.decode(String.self, forKey: .date))
        doc = LiveDoc(id: "w" + UUID().uuidString.lowercased(), created: Int64(Date().timeIntervalSince1970 * 1000), setup: setup, setupT: 1)
        doc.holes = try c.decode([Int?].self, forKey: .holes)
        doc.stats = try c.decode([HoleStats].self, forKey: .stats)
        guard doc.isValid else { return }
        for i in 0..<18 where holes[i] != nil || stats[i] != HoleStats() { doc.t[i] = Array(repeating: 1, count: LiveDoc.fields) }
    }
}

/// A finished round on its way to the iPhone, which works out the adjusted score.
struct WatchRound: Codable, Identifiable {
    var id: String
    /// The finished round. Rounds from the version before live sync have the fields below instead.
    var live: LiveDoc?
    var ended: Int64?

    var created: Int64?
    var date: String?
    var courseId: String?
    var course: String?
    var tee: String?
    var rating: Double?
    var slope: Int?
    var holes: [Int]?
    var pars: [Int]?
    var si: [Int]?
    var stats: [HoleStats]?
    var gross: Int?

    init(_ d: LiveDoc, now: Date = Date()) {
        id = d.id
        live = d
        ended = Int64(now.timeIntervalSince1970 * 1000)
    }
}
