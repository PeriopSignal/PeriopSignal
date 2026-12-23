import SwiftUI

/// More → Case log: totals first, then the count by operation.
struct CaseLogView: View {
    @Environment(CaseLog.self) private var log
    @State private var year: String?
    @State private var confirmDelete = false
    @State private var share: DeepDiveView.ShareItems?

    private var years: [String] { Array(Set(log.entries.map { String($0.month.prefix(4)) })).sorted(by: >) }
    private var shown: [CaseLogEntry] { log.entries.filter { year == nil || $0.month.hasPrefix(year ?? "") } }

    var body: some View {
        @Bindable var log = log
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsCard(title: "Case log") {
                    Toggle(isOn: $log.enabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Count my cases").font(PS.sys(size: 15))
                            Text("Ending a case adds its operation, the month and what was done. No names, ages, dates or rooms; it stays on this phone.")
                                .font(PS.sys(size: 12)).foregroundStyle(PS.fg3).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(PS.accent)
                }
                if log.entries.isEmpty {
                    Text(log.enabled ? "Nothing counted yet. The next case you end is the first." : "Turn it on to start counting.")
                        .font(PS.sys(size: 14)).foregroundStyle(PS.fg3).padding(.horizontal, 4)
                } else {
                    if years.count > 1 {
                        ChoiceChips(options: [(id: "", label: "All")] + years.map { (id: $0, label: $0) }, selected: year ?? "") { year = $0.isEmpty ? nil : $0 }
                    }
                    totals
                    operations
                    HStack(spacing: 10) {
                        Button { share = .init(items: [CaseLog.csv(shown)]) } label: { Label("Export", systemImage: "square.and.arrow.up") }.buttonStyle(GhostButtonStyle())
                        Button { confirmDelete = true } label: { Label("Delete all", systemImage: "trash").foregroundStyle(PS.red) }.buttonStyle(GhostButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 32).readableWidth()
        }
        .background(FeedBackground())
        .scrollContentBackground(.hidden)
        .navigationTitle("Case log")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $share) { s in ShareSheet(items: s.items).presentationDetents([.medium, .large]) }
        .confirmationDialog("Delete the whole case log?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { log.removeAll() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It cannot be brought back.") }
    }

    private var totals: some View {
        let l = shown
        let cells: [(String, Int)] = [("Cases", l.count), ("Cardiac", l.filter(\.cardiac).count), ("TEE", l.filter(\.tee).count),
                                      ("Blocks", l.map(\.blocks).reduce(0, +)), ("Neuraxial", l.filter(\.neuraxial).count), ("Arterial lines", l.filter(\.arterial).count),
                                      ("Central lines", l.filter(\.central).count), ("PA catheters", l.filter(\.pac).count)]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
            ForEach(cells, id: \.0) { c in
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(c.1)").font(PS.sys(size: 24, weight: .bold, design: .rounded)).foregroundStyle(PS.fg)
                    Text(c.0).font(PS.sys(size: 12)).foregroundStyle(PS.fg3).lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(PS.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var operations: some View {
        SettingsCard(title: "By operation") {
            ForEach(CaseLog.byType(shown), id: \.self) { c in
                HStack {
                    Text(c.name).font(PS.sys(size: 14.5)).foregroundStyle(PS.fg)
                    Spacer(minLength: 8)
                    Text("\(c.n)").font(PS.mono(size: 14, weight: .semibold)).foregroundStyle(PS.fg2)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
