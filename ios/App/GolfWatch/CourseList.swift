import SwiftUI

struct CourseList: View {
    @EnvironmentObject private var store: RoundStore

    var body: some View {
        NavigationStack {
            List {
                if !store.outbox.isEmpty {
                    Label(store.outbox.count == 1 ? "1 round waiting for your iPhone" : "\(store.outbox.count) rounds waiting for your iPhone",
                          systemImage: "iphone.and.arrow.forward")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(store.courses) { c in
                    NavigationLink(value: c) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).font(.headline)
                            Text(c.canScore ? (c.location ?? "") : "Total score only. Log it on your iPhone.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!c.canScore)
                }
                if store.courses.isEmpty { Text("No courses found. Connect to the internet and open the app again.") }
            }
            .navigationTitle("Courses")
            .navigationDestination(for: Course.self) { TeeList(course: $0) }
        }
    }
}

struct TeeList: View {
    @EnvironmentObject private var store: RoundStore
    let course: Course

    var body: some View {
        List(course.tees.filter(course.canScore), id: \.self) { t in
            Button { store.start(course, t) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.name).font(.headline)
                    Text("\(t.rating.formatted(.number.precision(.fractionLength(1)))) / \(t.slope)" + (is18(t.yards) ? " · \(t.yards!.reduce(0, +)) yds" : ""))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Tees")
    }
}
