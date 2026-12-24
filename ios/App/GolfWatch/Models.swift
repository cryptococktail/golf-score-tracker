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

    var used: Int { (p ?? 0) + sand + pen }
    var minScore: Int { max(1, used + 1, drop) }
}

enum Stat { case putts, sand, penalty, drop }

/// A round in progress, kept on the watch until it is saved.
struct Draft: Codable {
    static let maxScore = 15

    var date: String
    var courseId: String
    var course: String
    var tee: String
    var rating: Double
    var slope: Int
    var par: [Int]
    var si: [Int]?
    var yards: [Int]?
    var holes: [Int?] = Array(repeating: nil, count: 18)
    var stats = Array(repeating: HoleStats(), count: 18)
    var current = 0

    init?(course c: Course, tee t: Tee, date: Date = Date()) {
        guard let par = is18(t.par) ? t.par : (is18(c.par) ? c.par : nil) else { return nil }
        self.date = Draft.day(date)
        courseId = c.id
        course = c.name
        tee = t.name
        rating = t.rating
        slope = t.slope
        self.par = par
        si = is18(t.si) ? t.si : (is18(c.si) ? c.si : nil)
        yards = is18(t.yards) ? t.yards : nil
    }

    static func day(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    var isValid: Bool { par.count == 18 && holes.count == 18 && stats.count == 18 && (0..<18).contains(current) }
    var played: Int { holes.compactMap { $0 }.count }
    var firstEmpty: Int? { holes.firstIndex { $0 == nil } }
    var gross: Int { holes.compactMap { $0 }.reduce(0, +) }
    var toPar: Int { zip(holes, par).reduce(0) { sum, h in sum + (h.0.map { $0 - h.1 } ?? 0) } }
    var putts: Int { stats.compactMap(\.p).reduce(0, +) }
    var toParText: String { toPar == 0 ? "E" : toPar > 0 ? "+\(toPar)" : "\(toPar)" }

    /// Returns a message when the score can't go that low.
    @discardableResult
    mutating func setScore(_ value: Int, hole i: Int) -> String? {
        let v = min(Draft.maxScore, value), lo = stats[i].minScore
        if v < lo { return lo == 1 ? nil : "The putts, bunker shots, penalties and drops here need a score of at least \(lo)." }
        holes[i] = v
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
        }
        if d > 0 {
            let score = holes[i] ?? par[i]
            holes[i] = score
            let need = stat == .drop ? s.drop : s.used + 1
            if need > score { return "A score of \(score) has no room for that. Raise the score to \(need) first." }
        }
        stats[i] = s
        return nil
    }

    /// Moving on from an unscored hole records par, as the iPhone app's Next button does.
    mutating func next() {
        if holes[current] == nil { setScore(par[current], hole: current) }
        if current < 17 { current += 1 }
    }
}

/// A finished round on its way to the iPhone, which works out the adjusted score.
struct WatchRound: Codable, Identifiable {
    var id: String
    var created: Int
    var date: String
    var courseId: String
    var course: String
    var tee: String
    var rating: Double
    var slope: Int
    var holes: [Int]
    var pars: [Int]
    var si: [Int]?
    var stats: [HoleStats]
    var gross: Int

    init?(_ d: Draft, now: Date = Date()) {
        let scores = d.holes.compactMap { $0 }
        guard scores.count == 18 else { return nil }
        id = "w" + UUID().uuidString.lowercased()
        created = Int(now.timeIntervalSince1970 * 1000)
        date = d.date
        courseId = d.courseId
        course = d.course
        tee = d.tee
        rating = d.rating
        slope = d.slope
        holes = scores
        pars = d.par
        si = d.si
        stats = d.stats
        gross = d.gross
    }
}
