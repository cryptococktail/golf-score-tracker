import SwiftUI
import WatchKit

/// One hole per screen: the Digital Crown or the buttons set the score, a swipe changes hole.
struct ScoringView: View {
    @EnvironmentObject private var store: RoundStore
    @State private var crown = 0.0
    @State private var message: String?
    @State private var showDetails = false
    @State private var showCard = false
    @State private var forward = true
    @FocusState private var focused: Bool

    var body: some View {
        if let d = store.draft {
            NavigationStack {
                hole(d)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { showCard = true } label: { Image(systemName: "list.bullet").foregroundStyle(.white) }
                                .accessibilityLabel("Scorecard")
                        }
                    }
            }
            .sheet(isPresented: $showDetails, onDismiss: refocus) { DetailsView(hole: d.current) }
            .sheet(isPresented: $showCard, onDismiss: refocus) { CardView() }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { refocus() }
            }
        }
    }

    private func hole(_ d: Draft) -> some View {
        let i = d.current, score = d.holes[i], s = d.stats[i]
        return VStack(spacing: 4) {
            VStack(spacing: 0) {
                Text("Hole \(i + 1)").font(.headline)
                Text(([d.nineName, "Par \(d.par[i])"] + [d.yards.map { "\($0[i]) yds" }, d.si.map { "SI \($0[i])" }]).compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            HStack {
                step("minus", "One less", -1)
                Text("\(score ?? d.par[i])")
                    .font(.system(size: 52, weight: .heavy, design: .rounded)).monospacedDigit()
                    .foregroundStyle(score == nil ? ScoreColor.unset : ScoreColor.set)
                    .frame(maxWidth: .infinity)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel(score == nil ? "Not scored, par \(d.par[i])" : "Score \(score!)")
                step("plus", "One more", 1)
            }
            Button { showDetails = true } label: {
                Text(detailLine(s)).font(.caption).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
            }
            .buttonStyle(.bordered).controlSize(.small)
            Text(d.played == 0 ? "Swipe for the next hole" : "Gross \(d.gross) · \(d.toParText) · thru \(d.played)")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .id(i)
        .transition(.push(from: forward ? .trailing : .leading))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .focusable()
        .focused($focused)
        .digitalCrownRotation($crown, from: Double(min(s.minScore, score ?? d.par[i])), through: Double(Draft.maxScore), by: 1,
                              sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, now in turned(to: Int(now.rounded())) }
        // A score that arrives from the iPhone moves the crown's starting point too.
        .onChange(of: score) { syncCrown() }
        .onAppear(perform: refocus)
        // High priority, so a swipe that starts on a button changes hole instead of pressing it.
        .highPriorityGesture(DragGesture(minimumDistance: 20).onEnded { g in
            let x = g.translation.width, y = g.translation.height
            guard abs(x) > 30, abs(x) > abs(y) * 1.5 else { return }
            move(x < 0)
        })
    }

    private func step(_ icon: String, _ label: String, _ by: Int) -> some View {
        Button {
            guard let d = store.draft else { return }
            set((d.holes[d.current] ?? d.par[d.current]) + by)
        } label: { Image(systemName: icon).font(.title3.bold()).frame(width: 44, height: 44).background(.white.opacity(0.14), in: Circle()) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func detailLine(_ s: HoleStats) -> String {
        let parts = [s.p.map { "\($0) putt\($0 == 1 ? "" : "s")" }, s.f.flatMap { Drive(rawValue: $0)?.label },
                     s.sand > 0 ? "\(s.sand) bunker" : nil, s.pen > 0 ? "\(s.pen) pen" : nil, s.drop > 0 ? "\(s.drop) drop" : nil, s.ob > 0 ? "\(s.ob) OB" : nil].compactMap { $0 }
        return parts.isEmpty ? "Putts and more" : parts.joined(separator: " · ")
    }

    private func set(_ value: Int) {
        store.edit { message = $0.setScore(value, hole: $0.current) }
        syncCrown()
    }

    private func turned(to value: Int) {
        guard let d = store.draft, value != d.holes[d.current] ?? d.par[d.current] else { return }
        store.edit { $0.setScore(value, hole: $0.current) }
    }

    private func move(_ ahead: Bool) {
        guard let d = store.draft else { return }
        if ahead, d.current == d.active.upperBound - 1 {
            store.edit { $0.next() }
            showCard = true
            return
        }
        guard ahead || d.current > d.active.lowerBound else { return }
        forward = ahead
        WKInterfaceDevice.current().play(.click)
        withAnimation(.easeOut(duration: 0.2)) { store.edit { if ahead { $0.next() } else { $0.current -= 1 } } }
        syncCrown()
    }

    private func syncCrown() {
        guard let d = store.draft else { return }
        let v = Double(d.holes[d.current] ?? d.par[d.current])
        if crown.rounded() != v { crown = v }
    }

    private func refocus() { syncCrown(); focused = true }
}

private enum ScoreColor {
    static let set = Color.primary
    static let unset = Color.primary.opacity(0.4)
}

enum Drive: String, CaseIterable {
    case long = "O", hit = "H", left = "L", right = "R", short = "S"
    var label: String {
        switch self { case .long: "Long"; case .hit: "Hit"; case .left: "Left"; case .right: "Right"; case .short: "Short" }
    }
}

struct DetailsView: View {
    @EnvironmentObject private var store: RoundStore
    let hole: Int
    @State private var message: String?

    var body: some View {
        if let d = store.draft {
            let s = d.stats[hole]
            List {
                if let message { Text(message).font(.footnote).foregroundStyle(Color.flag) }
                row("Putts", .putts, s.p.map(String.init) ?? "–")
                VStack(alignment: .leading) {
                    Text("Drive")
                    LazyVGrid(columns: [GridItem(), GridItem()]) {
                        ForEach(Drive.allCases, id: \.self) { v in
                            Button(v.label) { store.edit { $0.setDrive(s.f == v.rawValue ? nil : v.rawValue, hole: hole) } }
                                .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(s.f == v.rawValue ? Color.flag : .white.opacity(0.14), in: Capsule())
                                .foregroundStyle(s.f == v.rawValue ? .black : .white)
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(s.f == v.rawValue ? .isSelected : [])
                        }
                    }
                }
                .padding(.vertical, 6)
                row("Bunker shots", .sand, "\(s.sand)")
                row("Penalty strokes", .penalty, "\(s.pen)")
                row("Drops", .drop, "\(s.drop)")
                row("Out of bounds", .ob, "\(s.ob)")
            }
            .navigationTitle("Hole \(hole + 1)")
        }
    }

    private func row(_ name: String, _ stat: Stat, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
            HStack {
                step("minus", "\(name), one less", stat, -1)
                Text(value).font(.title2.bold()).monospacedDigit().frame(maxWidth: .infinity)
                step("plus", "\(name), one more", stat, 1)
            }
        }
        .padding(.vertical, 6)
    }

    private func step(_ icon: String, _ label: String, _ stat: Stat, _ by: Int) -> some View {
        Button {
            store.edit { message = $0.bump(stat, by: by, hole: hole) }
            if message != nil { WKInterfaceDevice.current().play(.failure) }
        } label: { Image(systemName: icon).bold().frame(width: 40, height: 36).background(.white.opacity(0.14), in: Capsule()) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

/// Totals, saving, and a jump to any hole.
struct CardView: View {
    @EnvironmentObject private var store: RoundStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false

    var body: some View {
        if let d = store.draft {
            List {
                VStack(alignment: .leading) {
                    Text("\(d.gross) · \(d.toParText)").font(.title2.bold())
                    Text("\(d.played) of \(d.active.count) holes" + (d.putts > 0 ? " · \(d.putts) putts" : "")).font(.caption).foregroundStyle(.secondary)
                    Text("\(d.course), \(d.tee)" + (d.nineName.map { ", \($0)" } ?? "")).font(.caption2).foregroundStyle(.secondary)
                    if !d.doc.setup.players.isEmpty { Text("The other players’ scores are on your iPhone.").font(.caption2).foregroundStyle(.secondary) }
                    if let c = store.clash { Text("Your iPhone is scoring a different round, at \(c). Finish or discard one and the other shows here.").font(.caption2).foregroundStyle(Color.flag) }
                }
                .listRowBackground(Color.clear)
                if let e = d.firstEmpty {
                    if d.played > 0 {
                        Button("Go to hole \(e + 1), not scored yet") { go(e) }
                    }
                } else if let m = d.firstMisfit {
                    Button("Check hole \(m + 1): its putts and penalties don’t fit the score") { go(m) }
                } else {
                    Button("Save round") { store.finish() }
                        .bold().listItemTint(.fairway)
                    if store.saveFailed { Text("Could not save on this watch. Free up some space and try again.").font(.footnote).foregroundStyle(Color.flag) }
                }
                ForEach(d.active, id: \.self) { i in
                    Button { go(i) } label: {
                        HStack {
                            Text("Hole \(i + 1)")
                            Text("par \(d.par[i])").font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Text(d.holes[i].map(String.init) ?? "–").bold().monospacedDigit()
                        }
                    }
                }
                Button("Discard round", role: .destructive) { confirmDiscard = true }
            }
            .navigationTitle("Scorecard")
            .confirmationDialog(discardText(d), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard round", role: .destructive) { store.discard() }
            }
        }
    }

    private func discardText(_ d: Draft) -> String {
        "Discard this round on your watch and iPhone" + (d.doc.setup.players.isEmpty ? "" : ", with the other players’ scores") + "? Its scores can't be brought back."
    }

    private func go(_ i: Int) { store.edit { $0.current = i }; dismiss() }
}
