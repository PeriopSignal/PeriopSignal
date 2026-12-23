import Foundation
import Observation

/// Holds reference.json: the bundled copy first, the cached download if newer, then a refresh.
@MainActor
@Observable
final class ReferenceStore {
    private(set) var bundle: ReferenceBundle?
    private(set) var lastRefresh: Date?
    private var loaded = false
    @ObservationIgnored private var refreshing = false
    /// The saved download has been read, so the server only needs to say whether it changed.
    @ObservationIgnored private var holdsCopy = false
    /// A saved download the bundled copy was shown over (same date and build stamp, or older), until the server answers.
    @ObservationIgnored private var waiting: ReferenceBundle?

    /// Emergency checklists first, then by title.
    private(set) var quickrefs: [QuickRef] = []
    var peds: PedsData? { bundle?.peds }
    var caseTimers: CaseTimerData? { bundle?.caseTimers }
    var mtp: MtpData? { bundle?.mtp }
    var mcs: McsData? { bundle?.mcs }
    var tee: TeeData? { bundle?.tee }
    var prophylaxis: ProphylaxisData? { bundle?.prophylaxis }
    var askEndpoint: URL? {
        guard let s = bundle?.ask?.endpoint, let u = URL(string: s), u.scheme == "https" else { return nil }
        return u
    }

    func quickref(_ id: String) -> QuickRef? { bundle?.quickrefs.first { $0.id == id } }

    func load() async {
        guard !loaded else { return }
        loaded = true
        let local = await ReferenceLoader.loadLocal()
        if bundle == nil { show(local.shown) }
        holdsCopy = local.cached != nil
        if let c = local.cached, !local.identical, !local.cachedWins { waiting = c }
        await refresh()
    }

    /// Back in the app after a while (see PostStore.refreshIfStale).
    func refreshIfStale(now: Date = Date()) async {
        guard let last = lastRefresh, now.timeIntervalSince(last) > 3600 else { return }
        await refresh()
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let answer: (bundle: ReferenceBundle, data: Data, tag: String?)?
        do { answer = try await ReferenceLoader.update(holdsCopy: holdsCopy) } catch { return }
        lastRefresh = Date()
        guard let (fresh, data, tag) = answer else {
            // The saved download is what the server has now, so it is shown as a fresh one would be.
            if let c = waiting { waiting = nil; show(merged(c)) }
            return
        }
        waiting = nil
        if bundle.map({ fresh.isAtLeastAsNew(as: $0) }) ?? true {
            ReferenceLoader.saved.save(data, tag: tag)
            holdsCopy = true
        }
        show(merged(fresh))
    }

    /// The server's copy and the one on screen: the newer one, with any section only the other has.
    private func merged(_ fresh: ReferenceBundle) -> ReferenceBundle {
        guard let current = bundle else { return fresh }
        return fresh.isAtLeastAsNew(as: current) ? fresh.filling(from: current) : current.filling(from: fresh)
    }

    private func show(_ b: ReferenceBundle?) {
        // The gates first: a view that redraws for the new bundle already finds them set.
        DraftGate.update(from: b)
        ProphylaxisGate.update(from: b)
        CaseAntibiotics.refreshed = b?.caseTimers
        quickrefs = (b?.quickrefs ?? []).sorted { a, b in
            if a.isEmergency != b.isEmergency { return a.isEmergency }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
        bundle = b
    }

    #if DEBUG
    func inject(_ b: ReferenceBundle) { show(b); loaded = true }
    #endif
}
