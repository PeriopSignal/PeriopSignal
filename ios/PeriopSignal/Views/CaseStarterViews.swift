import SwiftUI

/// On an empty patient, under the quick-add line: the usual operations, one tap each.
struct CaseStarterChips: View {
    @Environment(PatientStore.self) private var patient
    @Environment(ReferenceStore.self) private var refs

    var body: some View {
        if DraftGate.shows("caseStarters"), let list = refs.bundle?.caseStarters?.starters, !list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(list) { s in
                        Button {
                            Haptics.light()
                            patient.update(discrete: true) { CaseStarters.apply(s, to: &$0, timers: refs.caseTimers) }
                        } label: {
                            Text(s.name).font(PS.sys(size: 14, weight: .medium)).foregroundStyle(PS.fg)
                                .padding(.horizontal, 14).frame(minHeight: 40)
                                .background(PS.surface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Start a " + s.name + " case")
                    }
                }
            }
            .scrollClipDisabled()
        }
    }
}

/// In the room: "Start ABG every 30 min · Glucose every 30 min", one tap, while they are not running.
struct UsualTimersButton: View {
    @Environment(PatientStore.self) private var patient
    @Environment(ReferenceStore.self) private var refs

    var body: some View {
        if DraftGate.shows("caseStarters"), DraftGate.shows("caseTimers"), let s = CaseStarters.starter(for: patient.record, in: refs.bundle?.caseStarters) {
            let waiting = CaseStarters.waiting(s, patient.record, timers: refs.caseTimers)
            if !waiting.isEmpty {
                Button {
                    Haptics.success()
                    patient.update(discrete: true) { CaseStarters.startChecks(s, in: &$0, timers: refs.caseTimers, now: Date()) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "timer").font(PS.sys(size: 15, weight: .semibold)).foregroundStyle(PS.action)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Start the usual timers").font(PS.sys(size: 14.5, weight: .semibold)).foregroundStyle(PS.fg)
                            Text(waiting.map { $0.def.name + " every " + NumText.short($0.minutes) + " min" }.joined(separator: " · "))
                                .font(PS.sys(size: 12)).foregroundStyle(PS.fg3)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(PS.surface, in: RoundedRectangle(cornerRadius: PS.cardRadius, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
