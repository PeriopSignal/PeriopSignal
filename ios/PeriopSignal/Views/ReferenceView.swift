import SwiftUI

/// Where to go from the Reference tab's lists and search results.
enum RefRoute: Hashable {
    case quickref(String)
    case score(String)
    case peds
    case local
    case infusions
    case neuraxial
    case fasting
    case airway
    case valves
    case intervention
    case ponv
    case chamber
    case diastolic
    case acls
    case abg
    case obEmergency
    case regionalFinder
    case blocks
    case neuraxialGuide
    case mtp
    case tee
    case mcs
    case caseTimers
    /// 1.12 (Ben, Nov 16): the surgical antibiotic prophylaxis calculator (SurgicalProphylaxisView); the quick reference it grew from
    /// stays reachable as `.quickref("ashp-surgical-prophylaxis")` ("Full guideline table", the feed, Ask and links).
    case prophylaxis
    case folder(RefFolder)

    /// Stable string for favorites and links ("score:rcri", "quickref:asra-last", "peds").
    var key: String {
        switch self {
        case .quickref(let id): return "quickref:" + id
        case .score(let id): return "score:" + id
        case .peds: return "peds"
        case .local: return "local"
        case .infusions: return "infusions"
        case .neuraxial: return "neuraxial"
        case .fasting: return "fasting"
        case .airway: return "airway"
        case .valves: return "valves"
        case .intervention: return "intervention"
        case .ponv: return "ponv"
        case .chamber: return "chamber"
        case .diastolic: return "diastolic"
        case .acls: return "acls"
        case .abg: return "abg"
        case .obEmergency: return "ob"
        case .regionalFinder: return "regional-finder"
        case .blocks: return "blocks"
        case .neuraxialGuide: return "neuraxial-guide"
        case .mtp: return "mtp"
        case .tee: return "tee"
        case .mcs: return "mcs"
        case .caseTimers: return "case-timers"
        case .prophylaxis: return "prophylaxis"
        case .folder(let f): return "folder:" + f.rawValue
        }
    }
    init?(key: String) {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts.first ?? "" {
        case "quickref" where parts.count == 2: self = .quickref(parts[1])
        case "score" where parts.count == 2: self = .score(parts[1])
        case "peds": self = .peds
        case "local": self = .local
        case "infusions": self = .infusions
        case "neuraxial": self = .neuraxial
        case "fasting": self = .fasting
        case "airway": self = .airway
        case "valves": self = .valves
        case "intervention": self = .intervention
        case "ponv": self = .ponv
        case "chamber": self = .chamber
        case "diastolic": self = .diastolic
        case "acls": self = .acls
        case "abg": self = .abg
        case "ob": self = .obEmergency
        case "regional-finder": self = .regionalFinder
        case "blocks": self = .blocks
        case "neuraxial-guide": self = .neuraxialGuide
        case "mtp": self = .mtp
        case "tee": self = .tee
        case "mcs": self = .mcs
        case "case-timers": self = .caseTimers
        case "prophylaxis": self = .prophylaxis
        case "folder" where parts.count == 2:
            // General Anesthesia joined Preoperative ("Preoperative & General"); old favorites and links land there.
            if parts[1] == "generalAnesthesia" { self = .folder(.preoperative); return }
            guard let f = RefFolder(rawValue: parts[1]) else { return nil }
            self = .folder(f)
        default: return nil
        }
    }
}

extension RefRoute {
    /// The route the Reference tab's lists show for this one: a favorite saved as "quickref:ashp-surgical-prophylaxis" is the calculator,
    /// and the calculator is the quick reference while the bundle lacks the section. Opening the quick reference itself (the feed, Ask,
    /// a link, "Full guideline table") still opens the table.
    var listed: RefRoute {
        if case .quickref(let id) = self, id == IntraopAntibiotic.referenceID, ProphylaxisGate.available { return .prophylaxis }
        if self == .prophylaxis, !ProphylaxisGate.available { return .quickref(IntraopAntibiotic.referenceID) }
        return self
    }
}

/// The Reference tab's folders. Each tool lives in one folder.
enum RefFolder: String, CaseIterable, Identifiable, Hashable {
    case emergency, preoperative, regional, cardiothoracic, medications, pediatrics
    var id: String { rawValue }
    var title: String {
        switch self {
        case .emergency: return "Emergency"
        case .preoperative: return "Preoperative & General"
        case .regional: return "Regional"
        case .cardiothoracic: return "Cardiothoracic"
        case .medications: return "Medications & Hematology"
        case .pediatrics: return "Pediatrics"
        }
    }
    var icon: String {
        switch self {
        case .emergency: return "bolt.heart"
        case .preoperative: return "checklist"
        case .regional: return "syringe"
        case .cardiothoracic: return "heart"
        case .medications: return "ivfluid.bag"
        case .pediatrics: return "figure.child"
        }
    }
    var tint: Color {
        switch self {
        case .emergency: return PS.accent
        case .preoperative: return PS.accent2
        case .regional: return Topics.info("regional").fg
        case .cardiothoracic: return Topics.info("cardiacSurgery").fg
        case .medications: return PS.green
        case .pediatrics: return Topics.info("pediatric").fg
        }
    }
    /// The tools in this folder, in display order.
    var items: [RefItem] {
        switch self {
        case .emergency: return [
            RefItem(route: .acls, icon: "waveform.path.ecg", title: "ACLS", blurb: "Code clock, checklists and doses as it runs"),
            RefItem(route: .obEmergency, icon: "figure.and.child.holdinghands", title: "OB Emergencies", blurb: "Arrest, hemorrhage and other obstetric crises"),
            RefItem(route: .quickref("asra-last"), icon: "cross.vial", title: "Local Anesthetic Toxicity", blurb: "Checklist with lipid doses for the weight"),
            RefItem(route: .quickref("mhaus-mh"), icon: "thermometer.high", title: "Malignant Hyperthermia", blurb: "Checklist with dantrolene for the weight"),
            RefItem(route: .airway, icon: "wind", title: "Difficult Airway", blurb: "Assessment in, plan and checklists out"),
        ] + (DraftGate.shows("mtp") ? [
            RefItem(route: .mtp, icon: "drop.fill", title: "Massive Transfusion", blurb: "Tally, ratio, calcium and lab prompts"),
        ] : [])
        // Preoperative and general anesthesia calculators in one list, from the preoperative visit to recovery.
        case .preoperative: return [
            RefItem(route: .score("rcri"), icon: "heart.text.square", title: "RCRI", blurb: "Cardiac risk for non-cardiac surgery"),
            RefItem(route: .score("ariscat"), icon: "lungs", title: "ARISCAT", blurb: "Postoperative pulmonary complications"),
            RefItem(route: .score("stopbang"), icon: "zzz", title: "STOP-BANG", blurb: "Sleep apnea screening"),
            RefItem(route: .score("apfel"), icon: "list.number", title: "APFEL PONV Score", blurb: "Adult risk of nausea and vomiting after surgery"),
            RefItem(route: .fasting, icon: "cup.and.saucer", title: "Fasting", blurb: "Last intake in, earliest start out"),
            // 1.12 (Ben, Nov 12: "Reference tab"): the prophylaxis card is listed here, not only found by search or from Case Timers.
            // Nov 16: it is a calculator (surgery and allergy in, agent, dose and redose out); a bundle without the section lists the card.
            RefItem.prophylaxis,
            RefItem(route: .ponv, icon: "pills", title: "PONV", blurb: "APFEL score, how many agents, rescue"),
            RefItem(route: .abg, icon: "testtube.2", title: "ABG Interpretation", blurb: "Primary disorder, compensation, mixed disorders"),
            RefItem(route: .score("aldrete"), icon: "bed.double", title: "Modified Aldrete", blurb: "Ready to leave recovery?"),
        ] + (DraftGate.shows("caseTimers") ? [
            RefItem(route: .caseTimers, icon: "timer", title: "Case Timers", blurb: "Antibiotic redose, heparin and ACT, lab checks"),
        ] : [])
        case .regional: return [
            RefItem(route: .regionalFinder, icon: "figure.stand", title: "Regional Technique Finder", blurb: "Mark the operative area, get neuraxial and block options"),
            RefItem(route: .blocks, icon: "dot.radiowaves.left.and.right", title: "Peripheral Nerve Blocks", blurb: "Placement, ultrasound view and volumes by block"),
            RefItem(route: .neuraxialGuide, icon: "figure.flexibility", title: "Neuraxial Guide", blurb: "Level, technique and dose by procedure"),
            RefItem(route: .neuraxial, icon: "drop.triangle", title: "Blocks on Anticoagulants", blurb: "Drug and last dose in, earliest block out"),
            RefItem(route: .local, icon: "syringe", title: "Local Anesthetic Doses", blurb: "One agent or a mixture, with Exparel"),
        ]
        case .cardiothoracic: return [
            RefItem(route: .valves, icon: "waveform.path.ecg.rectangle", title: "ASE Valve Severity Grading", blurb: "Echo numbers in, ASE grade out"),
            RefItem(route: .intervention, icon: "heart.circle", title: "AHA/ACC Valve Intervention", blurb: "Repair or replace? Prompted questions"),
            RefItem(route: .chamber, icon: "ruler", title: "ASE Chamber Quantification", blurb: "Sizes and function against the ASE cutoffs"),
            RefItem(route: .diastolic, icon: "waveform", title: "ASE Diastolic Function", blurb: "Grade and filling pressure, step by step"),
        ] + (DraftGate.shows("tee") ? [
            RefItem(route: .tee, icon: "camera.metering.center.weighted", title: "TEE Companion", blurb: "Views, what to check pre and post bypass, what changed"),
        ] : []) + (DraftGate.shows("mcs") ? [
            RefItem(route: .mcs, icon: "bolt.heart", title: "Mechanical Support", blurb: "LVAD, Impella, ECMO, IABP, ProtekDuo: questions and numbers"),
        ] : [])
        case .medications: return [
            RefItem(route: .infusions, icon: "ivfluid.bag", title: "Medications & Hematology", blurb: "Drips, single doses, blood products and factors"),
        ]
        case .pediatrics: return [
            RefItem(route: .peds, icon: "scalemass", title: "Pediatric Doses", blurb: "Doses, tube sizes, fluids and blood volume"),
        ]
        }
    }
    /// One line of contents for the folder row; a folder with one tool describes the tool instead.
    var summary: String { items.count == 1 ? items[0].blurb : items.map(\.title).joined(separator: " · ") }
    /// Where the folder row goes: straight to the tool when the folder holds only one.
    var route: RefRoute { items.count == 1 ? items[0].route : .folder(self) }
    /// How many lines the folder row's summary may take on the Reference home; nil is as many as it needs.
    /// Ben, Nov 20 (after an outside review): the Emergency row names every tool in the folder without an ellipsis, so malignant
    /// hyperthermia, difficult airway and massive transfusion can be read from the home screen. The other rows keep two lines.
    var summaryLineLimit: Int? { self == .emergency ? nil : 2 }
}

/// What the Reference home lists, top to bottom (a pure order, so a test can pin it).
/// Ben, Nov 20 (after an outside review): Emergency is always the first row, above the favorites, whatever has been starred;
/// the other folders keep their order below the favorites.
enum RefHomeSection: Hashable {
    /// The Emergency folder's row, alone in its own card.
    case emergency
    /// The last tools opened, as one line of chips; listed once there are any.
    case recents
    /// The starred tools; listed only while something is starred.
    case favorites
    /// The remaining folders, in `RefHomeSection.otherFolders` order.
    case folders

    static func order(hasFavorites: Bool, hasRecents: Bool = false) -> [RefHomeSection] {
        [.emergency] + (hasRecents ? [.recents] : []) + (hasFavorites ? [.favorites] : []) + [.folders]
    }

    /// The folders under the favorites: every folder but Emergency, in the order the folders are declared.
    static var otherFolders: [RefFolder] { RefFolder.allCases.filter { $0 != .emergency } }
}

/// A star in the toolbar of every tool, to add it to the favorites at the top of the tab.
struct FavoriteToolbar: ViewModifier {
    @Environment(ReferenceStore.self) private var refs
    @Environment(FavoritesStore.self) private var favorites
    var route: RefRoute
    func body(content: Content) -> some View {
        if case .folder = route {
            content
        } else {
            content.toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // The key the Reference tab lists the route under: starring the table opened directly stars the calculator that
                    // stands for it, so the star, the folder tile and the favorites tile always agree.
                    let key = route.listed.key
                    let on = favorites.contains(key)
                    Button {
                        Haptics.light()
                        withAnimation(.snappy) { favorites.toggle(key) }
                    } label: { Image(systemName: on ? "star.fill" : "star") }
                    .accessibilityLabel(on ? "Remove from favorites" : "Add to favorites")
                }
                // The ⋯ menu; nothing (no menu) until there is an address to write to.
                if let item = RefItem.item(for: route), refs.bundle?.contact?.email != nil {
                    ToolbarItem(placement: .secondaryAction) { ReportProblemButton(item: item.title, id: item.route.key) }
                }
            }
        }
    }
}

struct RefItem: Hashable, Identifiable {
    var route: RefRoute
    var icon: String
    var title: String
    var blurb: String
    var id: RefRoute { route }

    static var all: [RefItem] { RefFolder.allCases.flatMap(\.items) }
    static func item(for route: RefRoute) -> RefItem? { all.first { $0.route == route.listed } }

    /// The Surgical Antibiotic Prophylaxis item: the calculator, or (while the bundle has no "prophylaxis" section) the quick reference.
    static var prophylaxis: RefItem {
        ProphylaxisGate.available
            ? RefItem(route: .prophylaxis, icon: "shield.lefthalf.filled", title: "Surgical Antibiotic Prophylaxis", blurb: "Surgery and allergy in, agent, dose and redose out")
            : RefItem(route: .quickref(IntraopAntibiotic.referenceID), icon: "shield.lefthalf.filled", title: "Surgical Antibiotic Prophylaxis", blurb: "Recommended and β-lactam allergy agents by surgery")
    }
    static func item(forKey key: String) -> RefItem? { RefRoute(key: key).flatMap { item(for: $0) } }
    /// The folder a tool lives in.
    static func folder(of route: RefRoute) -> RefFolder? { RefFolder.allCases.first { $0.items.contains { $0.route == route } } }
}

/// The Reference tab: five folders of calculators and condensed society references, with one search
/// across all of it and the feed.
struct ReferenceView: View {
    @Environment(PostStore.self) private var store
    @Environment(ReadStore.self) private var read
    @Environment(ReferenceStore.self) private var refs
    @Environment(Router.self) private var router
    @Environment(FavoritesStore.self) private var favorites
    @State private var path = NavigationPath()
    @State private var webLink: WebLink?
    @State private var query = ""
    @State private var ask: AskPrompt?
    /// Passes a child's weight and age from the pediatric calculator to the local anesthetic one, once.
    @State private var handoff = PatientHandoff()
    @Environment(TipCenter.self) private var tips
    @State private var recents = RecentTools()
    /// The tool last shown and how deep in the path it was: the same one asked for again is brought back, not started over.
    @State private var shown: (route: RefRoute, depth: Int)?
    /// The footer's ⓘ: how the tools work and when the content was reviewed (open in screenshots with -ps.evidence.open 1).
    @State private var footerInfo = LaunchSeed.bool("ps.evidence.open")

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searching: Bool { !trimmed.isEmpty }

    private var home: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if searching {
                    ReferenceSearchResults(query: trimmed, path: listPath) { ask = AskPrompt(question: trimmed) }
                } else {
                    ForEach(RefHomeSection.order(hasFavorites: !favorites.keys.isEmpty, hasRecents: !recentItems.isEmpty), id: \.self) { homeSection($0) }
                    footer
                }
            }
            .tipFrame(TipTarget.referenceTop, in: tips)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 28)
            // Screenshot runs: -ps.patient.width 375 lays the home out as on that width (the CI simulator is wider).
            .modifier(DebugContentWidth())
        }
        .readTipFrames(tips.isShowing, into: tips)
        .background(FeedBackground())
        .scrollContentBackground(.hidden)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Drug, score, society, procedure")
        .navigationTitle("Reference")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    private func destinations<V: View>(_ root: V) -> some View {
        root
            .navigationDestination(for: RefRoute.self) { route in
                destination(route).modifier(FavoriteToolbar(route: route))
                    // No tip ever shows on an emergency tool (a first open may be a real emergency).
                    .blocksTips(!TipSet.allowed(onRouteKey: route.key), id: "reference:" + route.key, in: tips)
                    .onAppear {
                        shown = (route, path.count)
                        recents.opened(route)
                    }
            }
            .navigationDestination(for: Post.self) { post in
                DeepDiveView(post: post, onOpenPaper: { webLink = WebLink(url: $0) })
            }
            .listenBar()
    }

    @Environment(\.horizontalSizeClass) private var sizeClass
    private var wide: Bool { WideLayout.on(sizeClass) }
    private var listPath: Binding<NavigationPath> { WideLayout.listPath($path, wide: wide) }

    /// Opened from the list: on an iPad it takes the place of what is on the right.
    private func openFromList<V: Hashable>(_ v: V) {
        if wide { path = NavigationPath() }
        path.append(v)
    }

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 0) {
                    NavigationStack { home }.frame(width: WideLayout.listWidth)
                    Rectangle().fill(PS.line2).frame(width: 1).ignoresSafeArea()
                    NavigationStack(path: $path) { destinations(WideEmptyDetail(text: "Choose a tool", icon: "books.vertical")) }
                }
            } else {
                NavigationStack(path: $path) { destinations(home) }
            }
        }
        .environment(handoff)
        .fullScreenCover(item: $webLink) { link in
            SafariView(url: link.url).ignoresSafeArea()
        }
        .sheet(item: $ask) { prompt in
            AskView(question: prompt.question,
                    onOpenPost: { post in ask = nil; path.append(post) },
                    onOpenRef: { ref in ask = nil; path.append(RefRoute.quickref(ref.id)) })
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .onAppear { consumePending(); offerTips() }
        .onChange(of: router.pendingRefRoute) { _, _ in consumePending() }
        .onChange(of: refs.quickrefs.count) { _, _ in consumePending() }
        .onChange(of: path.count) { _, _ in offerTips() }
        .onChange(of: router.selectedTab) { _, _ in offerTips() }
        .onChange(of: tips.isShowing) { _, _ in offerTips() }
    }

    /// The Reference home's first-visit tips: the search field, then the first folder while there are no favorites.
    /// Only on the home itself (no tool open, not searching), once nothing else shows.
    private func offerTips() {
        guard !tips.isShowing, !tips.seen(TipSet.referenceHome(hasFavorites: false)) || Tips.launch(for: .referenceHome(hasFavorites: false)) != .normal else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            guard router.selectedTab == .reference, path.isEmpty, !searching, router.pendingRefRoute == nil else { return }
            withAnimation(.easeOut(duration: 0.25)) { _ = tips.offer(.referenceHome(hasFavorites: !favorites.keys.isEmpty)) }
        }
    }

    /// The disclaimer stays in view at the foot; how the tools work and the review date sit behind its ⓘ (1.8.1).
    @ViewBuilder private var footer: some View {
        let updated: String? = refs.bundle?.updated
        let reviewed = updated.map { " Content reviewed \(PSDate.monthYear($0))." } ?? ""
        InfoTitle(caption: "Calculators ask for what they need and give the answer; the condensed references cite their society document and link to it. Confirm against the source before acting." + reviewed,
                  open: $footerInfo, captionFont: PS.sys(size: 12), spacing: 6) {
            Text("A reference aid for licensed clinicians: confirm against the source and your institution's protocols before acting. Not reviewed or cleared by the FDA.")
                .font(PS.sys(size: 12)).foregroundStyle(PS.fg3).lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder private func destination(_ route: RefRoute) -> some View {
        RefDestination(route: route, push: { path.append($0) }, openURL: { webLink = WebLink(url: $0) }, path: $path, handoff: handoff)
    }

    /// Opens a route requested from a link or launch argument once its content exists.
    private func consumePending() {
        guard let route = router.pendingRefRoute else { return }
        if case .quickref(let id) = route, refs.quickref(id) == nil { return }   // wait for the bundle
        router.pendingRefRoute = nil
        // Asked for while it is open (a code is running, the checklist has ticks): it stays as it is.
        if let s = shown, s.route == route, s.depth == path.count { return }
        path = NavigationPath()
        path.append(route)
    }

    // MARK: Recently used

    /// Not the starred tools: they are just below.
    private var recentItems: [RefItem] { recents.items(starred: favorites.keys) }

    private var recentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "Recently used").padding(.leading, 2)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recentItems) { item in
                        Button { openFromList(item.route) } label: {
                            Label(item.title, systemImage: item.icon)
                                .font(PS.sys(size: 14, weight: .medium)).foregroundStyle(PS.fg)
                                .lineLimit(1)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(PS.surface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    // MARK: Favorites

    private var favoritesSection: some View {
        let items = favorites.keys.compactMap { RefItem.item(forKey: $0) }
        return VStack(alignment: .leading, spacing: 12) {
            Eyebrow(text: "Favorites").padding(.leading, 2)
            TileGrid(items: items) { item in
                CalculatorTile(icon: item.icon, title: item.title, blurb: item.blurb, starred: true) { openFromList(item.route) }
                    .contextMenu { Button(role: .destructive) { favorites.toggle(item.route.key) } label: { Label("Remove from favorites", systemImage: "star.slash") } }
            }
        }
    }

    // MARK: Folders

    /// One section of the home, in the order `RefHomeSection.order` gives.
    @ViewBuilder private func homeSection(_ section: RefHomeSection) -> some View {
        switch section {
        case .emergency: folderList([.emergency])
        case .recents: recentsSection
        case .favorites: favoritesSection
        case .folders: folderList(RefHomeSection.otherFolders)
        }
    }

    /// A card of folder rows. The first folder on the page carries the first-visit tip's target (Emergency, now the top row).
    private func folderList(_ list: [RefFolder]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, f in
                    Button { openFromList(f.route) } label: { RefFolderRow(folder: f) }
                        .buttonStyle(.plain)
                        .tipFrame(f == .emergency ? TipTarget.referenceFirstFolder : "reference.folder.\(f.rawValue)", in: tips)
                    if i < list.count - 1 { Hairline().padding(.leading, 70) }
                }
            }
            .background(PS.surface, in: RoundedRectangle(cornerRadius: PS.cardRadius, style: .continuous))
        }
    }
}

/// One folder row on the Reference home: icon, title and a summary of its tools, the number of tools and a chevron.
/// A row whose summary wraps (Emergency, `summaryLineLimit` nil) puts the count and the chevron on the title line and lays out from
/// the top, as the other wrapping rows (`QuickRefRow`, `GuidelineRow`) do, so the wrapped text keeps the row's full width and the
/// chevron never sits in the middle of a three-line summary.
struct RefFolderRow: View {
    @Environment(ReferenceStore.self) private var refs
    var folder: RefFolder

    private var count: some View {
        Group {
            if folder.items.count > 1 { Text("\(folder.items.count)").font(PS.mono(size: 11, weight: .semibold)).foregroundStyle(PS.fg3) }
        }
    }
    private var chevron: some View {
        Image(systemName: "chevron.right").font(PS.sys(size: 12, weight: .semibold)).foregroundStyle(PS.fg3)
    }
    private var icon: some View {
        Image(systemName: folder.icon)
            .font(PS.sys(size: 17, weight: .semibold))
            .foregroundStyle(folder.tint)
            .frame(width: 40, height: 40)
            .background(folder.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    private var title: some View { Text(folder.title).font(PS.serif(size: 17)).foregroundStyle(PS.fg) }
    private var summary: some View {
        Text(folder.summary).font(PS.sys(size: 12)).foregroundStyle(PS.fg2)
            .lineLimit(folder.summaryLineLimit)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        // Which tools a folder holds depends on the reference file, which is read just after launch.
        let _ = refs.bundle != nil
        Group {
            if folder.summaryLineLimit == nil {
                HStack(alignment: .top, spacing: 14) {
                    icon
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            title
                            Spacer(minLength: 0)
                            count
                            chevron
                        }
                        summary
                    }
                }
            } else {
                HStack(spacing: 14) {
                    icon
                    VStack(alignment: .leading, spacing: 3) {
                        title
                        summary
                    }
                    Spacer(minLength: 0)
                    count
                    chevron
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

/// One folder: its tools as tiles. Long-press a tile to star it.
struct FolderView: View {
    @Environment(ReferenceStore.self) private var refs
    @Environment(FavoritesStore.self) private var favorites
    var folder: RefFolder
    @Binding var path: NavigationPath

    var body: some View {
        let _ = refs.bundle != nil   // as in RefFolderRow
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TileGrid(items: folder.items) { item in
                    let on = favorites.contains(item.route.key)
                    CalculatorTile(icon: item.icon, title: item.title, blurb: item.blurb, starred: on) { path.append(item.route) }
                        .contextMenu {
                            Button { favorites.toggle(item.route.key) } label: { Label(on ? "Remove from favorites" : "Add to favorites", systemImage: on ? "star.slash" : "star") }
                        }
                }
                EvidenceNote("Long-press a tool to add it to your favorites at the top of the tab; the star in each tool's toolbar does the same." + (folder == .emergency ? " ACLS starts its code clock when it opens. The checklists take the patient's weight at the top and work out the doses; the weight clears when you leave." : ""), title: folder == .emergency ? "How these work" : "Favorites")
                    .padding(.horizontal, 2)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 28)
        }
        .background(FeedBackground())
        .scrollContentBackground(.hidden)
        .navigationTitle(folder.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

/// Two-column tiles; the tiles in a row share one height, so a wrapped title never leaves its
/// neighbour floating.
struct TileGrid<Item: Identifiable, Tile: View>: View {
    var items: [Item]
    @ViewBuilder var tile: (Item) -> Tile

    var body: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { i in
                GridRow {
                    tile(items[i])
                    if i + 1 < items.count {
                        tile(items[i + 1])
                    } else {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    }
                }
            }
        }
    }
}

struct CalculatorTile: View {
    var icon: String
    var title: String
    var blurb: String
    var starred = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(PS.sys(size: 17, weight: .semibold))
                        .foregroundStyle(PS.accent)
                    Spacer()
                    if starred { Image(systemName: "star.fill").font(PS.sys(size: 11)).foregroundStyle(PS.accent) }
                }
                .frame(height: 22)
                Text(title)
                    .font(PS.serif(size: 16.5))
                    .foregroundStyle(PS.fg)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(blurb)
                    .font(PS.sys(size: 12))
                    .foregroundStyle(PS.fg2)
                    .lineSpacing(1)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(PS.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct QuickRefRow: View {
    var ref: QuickRef
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(ref.title)
                        .font(PS.serif(size: 15.5))
                        .foregroundStyle(PS.fg)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if ref.isEmergency {
                            Eyebrow(text: "Emergency", color: PS.accent, size: 9.5)
                        } else {
                            Circle().fill(Topics.info(ref.topic ?? "general").fg).frame(width: 7, height: 7)
                        }
                        Text(ref.societyShort).fontWeight(.semibold)
                        if let y = ref.year {
                            Text("·").foregroundStyle(PS.fg3)
                            Text(String(y))
                        }
                    }
                    .font(PS.sys(size: 12))
                    .foregroundStyle(PS.fg2)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(PS.sys(size: 12, weight: .semibold)).foregroundStyle(PS.fg3).padding(.top, 4)
            }
            .padding(.horizontal, 18).padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Search across everything

/// A question handed to the Ask sheet.
struct AskPrompt: Identifiable {
    var question: String
    var id: String { question }
}

struct ReferenceSearchResults: View {
    @Environment(PostStore.self) private var store
    @Environment(ReadStore.self) private var read
    @Environment(ReferenceStore.self) private var refs
    var query: String
    @Binding var path: NavigationPath
    var onAsk: () -> Void = {}

    private var askAvailable: Bool { AskEngine.onDeviceAvailable || refs.askEndpoint != nil }

    private var q: String { query.lowercased() }

    /// Words that bring up each guided tool; the content it is built on is searched as well.
    static func keywords(for route: RefRoute) -> [String] {
        switch route {
        case .peds: return ["pediatric", "peds", "child", "weight", "dose", "dosing", "ett", "tube", "lma", "fluid", "blood volume", "mabl"]
        case .local: return ["local anesthetic", "local anaesthetic", "max dose", "maximum dose", "exparel", "liposomal", "mixture", "toxicity", "mg/kg"]
        case .infusions: return ["infusion", "drip", "pressor", "vasopressor", "inotrope", "vasodilator", "hemodynamic", "bolus", "mcg/kg/min", "hematolog", "coagulation", "factor", "pcc", "antifibrinolytic", "transfus", "blood product", "red cell", "rbc", "prbc", "ffp", "plasma", "platelet", "cryo", "sedation", "antiarrhythmic"]
        case .neuraxial: return ["anticoag", "neuraxial", "epidural", "spinal", "block", "heparin", "enoxaparin", "lmwh", "warfarin", "apixaban", "rivaroxaban", "edoxaban", "dabigatran", "doac", "fondaparinux", "clopidogrel", "prasugrel", "ticagrelor", "aspirin", "thrombolytic", "asra"]
        case .fasting: return ["npo", "fasting", "fast", "clear liquid", "breast milk", "formula", "meal", "gum", "aspiration"]
        case .airway: return ["airway", "intubat", "laryngoscop", "cricothyr", "cannot ventilate", "cicv", "awake", "videolaryngoscope", "supraglottic", "lma"]
        case .valves: return ["cardiothoracic", "cardiac", "valve", "valvular", "echo", "tee", "stenosis", "regurgitation", "aortic", "mitral", "tricuspid", "vena contracta", "eroa", "pisa", "gradient", "ase"]
        case .intervention: return ["cardiothoracic", "cardiac", "valve", "valvular", "stenosis", "regurgitation", "aortic", "mitral", "tricuspid", "tavi", "tavr", "savr", "avr", "teer", "mitraclip", "pmbc", "commissurotomy", "repair", "replacement", "prosthesis", "mechanical", "bioprosthe", "acc", "aha"]
        case .ponv: return ["ponv", "nausea", "vomiting", "antiemetic", "apfel", "ondansetron", "dexamethasone", "droperidol", "amisulpride", "aprepitant", "scopolamine", "palonosetron", "granisetron", "promethazine", "rescue", "prophylaxis"]
        case .chamber: return ["cardiothoracic", "cardiac", "echo", "tee", "ase", "chamber", "quantification", "dilated", "dilation", "lvidd", "lvedd", "lvesd", "lv size", "lv mass", "hypertrophy", "wall thickness", "rwt", "ejection fraction", "lvef", "la volume", "lavi", "atrial", "rv", "right ventricle", "tapse", "fac", "basal", "tricuspid annulus", "annulus", "aorta", "aortic root", "sinus", "sinuses of valsalva", "ivc", "ra pressure", "right atrium", "rvot", "strain", "rimp", "tei", "s prime"]
        case .diastolic: return ["cardiothoracic", "cardiac", "echo", "tee", "ase", "diastolic", "diastology", "dysfunction", "filling pressure", "lap", "e/e", "e/a", "tr velocity", "la strain", "lars", "pulmonary vein", "hfpef", "relaxation", "restrictive"]
        case .acls: return ["acls", "pals", "code", "code blue", "cardiac arrest", "arrest", "cpr", "resuscitation", "defibrillation", "defibrillator", "shock", "vf", "vt", "pea", "asystole", "epinephrine", "adrenaline", "amiodarone", "lidocaine", "bradycardia", "tachycardia", "atropine", "adenosine", "cardioversion", "pacing", "rosc", "post-arrest", "cals", "resternotomy", "cardiac surgery arrest", "anaphylaxis", "allergic reaction", "timer"]
        case .abg: return ["abg", "blood gas", "arterial blood gas", "acid", "base", "acid-base", "acidosis", "alkalosis", "acidemia", "alkalemia", "ph", "paco2", "pco2", "hco3", "bicarbonate", "compensation", "winter", "respiratory acidosis", "metabolic acidosis", "respiratory alkalosis", "metabolic alkalosis", "mixed disorder", "henderson"]
        case .obEmergency: return ["ob", "obstetric", "obstetrics", "pregnancy", "pregnant", "maternal", "labor", "labour", "cesarean", "caesarean", "c-section", "postpartum", "hemorrhage", "haemorrhage", "pph", "atony", "oxytocin", "carboprost", "methylergonovine", "misoprostol", "tranexamic", "amniotic fluid embolism", "afe", "eclampsia", "preeclampsia", "magnesium", "perimortem", "resuscitative hysterotomy", "uterine displacement", "high spinal", "total spinal", "stanford"]
        case .regionalFinder: return ["regional", "block", "nerve block", "neuraxial", "spinal", "epidural", "incision", "dermatome", "surgery site", "technique", "which block", "analgesia"]
        case .blocks: return ["regional", "block", "nerve block", "peripheral", "pnb", "nysora", "ultrasound", "interscalene", "supraclavicular", "infraclavicular", "axillary", "suprascapular", "cervical plexus", "femoral", "adductor", "saphenous", "sciatic", "popliteal", "ipack", "pericapsular", "peng", "fascia iliaca", "obturator", "lateral femoral cutaneous", "ankle", "tap", "transversus", "rectus sheath", "quadratus", "erector", "esp", "paravertebral", "pecs", "serratus", "parasternal", "pifb", "pecto-intercostal", "sternotomy", "ilioinguinal", "caudal", "wrist", "volume"]
        case .neuraxialGuide: return ["neuraxial", "spinal", "epidural", "cse", "combined spinal", "intrathecal", "bupivacaine", "chloroprocaine", "ropivacaine", "dermatome", "level", "t4", "t10", "saddle", "cesarean", "c-section", "laparotomy", "appendectomy", "hip", "knee", "hernia", "turp", "anal", "perianal", "hemorrhoid", "labor"]
        case .mtp: return ["mtp", "massive transfusion", "transfusion", "hemorrhage", "haemorrhage", "bleeding", "trauma", "blood product", "ratio", "1:1:1", "calcium", "ionized calcium", "cryo", "fibrinogen", "txa", "tranexamic", "pcc", "kcentra", "whole blood", "damage control"]
        case .tee: return ["cardiothoracic", "cardiac", "tee", "transesophageal", "echo", "views", "probe", "midesophageal", "transgastric", "pre-bypass", "post-bypass", "cpb", "rwma", "sam", "paravalvular", "dvi", "cabg", "mitral repair", "avr"]
        case .mcs: return ["cardiothoracic", "cardiac", "mcs", "mechanical support", "lvad", "heartmate", "vad", "impella", "ecmo", "ecls", "va ecmo", "vv ecmo", "iabp", "balloon pump", "protekduo", "rvad", "purge", "suction event", "pulsatility"]
        case .caseTimers: return ["timer", "case timer", "redose", "antibiotic", "cefazolin", "heparin", "act", "protamine", "bypass", "cpb", "glucose", "abg", "reminder"]
        case .prophylaxis: return ["antibiotic", "antibiotics", "prophylaxis", "surgical prophylaxis", "ssi", "surgical site infection", "cefazolin", "redose", "allergy", "beta-lactam", "mrsa", "vancomycin", "ashp"]
        case .quickref, .score, .folder: return []
        }
    }

    private func matches(_ item: RefItem) -> Bool {
        switch item.route {
        case .quickref, .folder: return false          // quick references have their own list
        case .prophylaxis:
            // Found by the words the quick reference was found by (its keywords and its text), now that the calculator stands for it.
            let card = refs.quickref(refs.prophylaxis?.quickref ?? IntraopAntibiotic.referenceID)
            return wordsMatch(item.route) || (card?.searchText.contains(q) ?? false)
        case .score(let id): return Scores.byID(id)?.searchText.contains(q) ?? false
        case .peds:
            guard let p = refs.peds else { return false }
            return wordsMatch(item.route) || p.drugs.contains { $0.name.lowercased().contains(q) }
        case .local:
            guard let p = refs.peds else { return false }
            return wordsMatch(item.route) || p.localAnesthetics.contains { $0.name.lowercased().contains(q) }
        case .infusions:
            guard let data = refs.bundle?.infusions else { return false }
            return wordsMatch(item.route) || data.groups.contains { g in g.drugs.contains { ($0.name + " " + $0.use + " " + ($0.role ?? "")).lowercased().contains(q) } }
        case .neuraxial, .fasting, .airway, .valves, .intervention, .ponv, .chamber, .diastolic, .acls, .abg, .regionalFinder, .neuraxialGuide, .obEmergency, .mtp, .tee, .mcs, .caseTimers:
            return wordsMatch(item.route)
        case .blocks:
            guard let data = refs.bundle?.regional else { return wordsMatch(item.route) }
            return wordsMatch(item.route) || data.blocks.contains { $0.name.lowercased().contains(q) }
        }
    }
    private func wordsMatch(_ route: RefRoute) -> Bool {
        Self.keywords(for: route).contains { $0.contains(q) || q.contains($0) }
    }

    private var tools: [RefItem] { RefItem.all.filter(matches) }
    /// The prophylaxis quick reference is not listed on its own while the calculator stands for it.
    private var quickrefs: [QuickRef] {
        refs.quickrefs.filter { !(ProphylaxisGate.available && $0.id == IntraopAntibiotic.referenceID) && $0.searchText.contains(q) }
    }
    private var papers: [Post] {
        store.matching(q)
    }

    var body: some View {
        // Each list once per redraw: they are read many times below, some in every row.
        let tools = self.tools, quickrefs = self.quickrefs, papers = self.papers
        let nothing = tools.isEmpty && quickrefs.isEmpty && papers.isEmpty
        if nothing {
            VStack(spacing: 10) {
                ContentUnavailableView.search(text: query)
                AskRow(query: query, available: askAvailable, action: onAsk)
            }
            .padding(.top, 30)
        } else {
            if !tools.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Eyebrow(text: "Calculators & guides").padding(.leading, 2)
                    TileGrid(items: tools) { item in
                        CalculatorTile(icon: item.icon, title: item.title, blurb: item.blurb) { path.append(item.route) }
                    }
                }
            }
            if !quickrefs.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Eyebrow(text: "Quick references").padding(.leading, 2)
                    VStack(spacing: 0) {
                        ForEach(Array(quickrefs.enumerated()), id: \.element.id) { i, ref in
                            QuickRefRow(ref: ref) { path.append(RefRoute.quickref(ref.id)) }
                            if i < quickrefs.count - 1 { Hairline().padding(.leading, 18) }
                        }
                    }
                    .background(PS.surface, in: RoundedRectangle(cornerRadius: PS.cardRadius, style: .continuous))
                }
            }
            if !papers.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Eyebrow(text: "In the feed").padding(.leading, 2)
                        Spacer()
                        Text("\(papers.count)").font(PS.mono(size: 11, weight: .semibold)).foregroundStyle(PS.fg3)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(papers.prefix(25).enumerated()), id: \.element.id) { i, post in
                            GuidelineRow(post: post, isUnread: read.isUnread(post)) { path.append(post) }
                            if i < min(papers.count, 25) - 1 { Hairline().padding(.leading, 18) }
                        }
                    }
                    .background(PS.surface, in: RoundedRectangle(cornerRadius: PS.cardRadius, style: .continuous))
                }
            }
            AskRow(query: query, available: askAvailable, action: onAsk)
        }
    }
}

/// A guideline or paper row: headline, then journal · kind · date with the topic dot.
struct GuidelineRow: View {
    var post: Post
    var isUnread: Bool
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(post.headline)
                        .font(PS.serif(size: 15.5))
                        .foregroundStyle(PS.fg)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Circle().fill(Topics.info(post.primaryTopic).fg).frame(width: 7, height: 7)
                        Text(post.journal).fontWeight(.semibold)
                        Text("·").foregroundStyle(PS.fg3)
                        Text(post.kind)
                        Text("·").foregroundStyle(PS.fg3)
                        Text(PSDate.display(post.date, long: true))
                        if post.isLandmark { Eyebrow(text: "Landmark", color: PS.accent, size: 9.5) }
                        if isUnread { UnreadDot() }
                    }
                    .font(PS.sys(size: 12))
                    .foregroundStyle(PS.fg2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(PS.sys(size: 12, weight: .semibold)).foregroundStyle(PS.fg3).padding(.top, 4)
            }
            .padding(.horizontal, 18).padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A Reference tool or card for a route: pushed from the Reference tab, and from My Patient for its prompts.
struct RefDestination: View {
    @Environment(ReferenceStore.self) private var refs
    var route: RefRoute
    var push: (RefRoute) -> Void
    var openURL: (URL) -> Void
    /// The Reference tab's path, for folders; nil elsewhere.
    var path: Binding<NavigationPath>?
    var handoff: PatientHandoff
    /// Opened from My Patient's stack: the calculators that can work on the case (the prophylaxis one) are bound to it.
    var caseBound = false

    /// Ben, Nov 23: a calculator is rebuilt, and so refilled from the case, when the current case changes (CaseScope says which).
    var body: some View {
        tool.caseScoped(CaseScope.resetsOnCaseChange(route))
    }

    @ViewBuilder private var tool: some View {
                switch route {
                case .quickref(let id):
                    if let ref = refs.quickref(id) {
                        QuickRefView(ref: ref, onOpen: { openURL($0) })
                    } else {
                        ContentUnavailableView("Not available offline yet", systemImage: "wifi.slash", description: Text("This reference arrives with the next refresh."))
                    }
                case .score(let id):
                    if let def = Scores.byID(id) { ScoreCalculatorView(def: def, onOpen: { openURL($0) }, onOpenRef: { push($0) }) }
                case .peds:
                    PedsCalculatorView(onOpen: { openURL($0) }, onOpenLocal: { w, y in
                        handoff.pass(weightKg: w, ageYears: y)
                        push(RefRoute.local)
                    })
                case .local:
                    LocalAnestheticView(onOpen: { openURL($0) })
                case .infusions:
                    InfusionsView(onOpen: { openURL($0) })
                case .neuraxial:
                    NeuraxialTimingView(onOpen: { openURL($0) }, onOpenTable: { push(RefRoute.quickref("asra-anticoagulation")) })
                case .fasting:
                    FastingView(onOpen: { openURL($0) }, onOpenCard: { push(RefRoute.quickref("asa-fasting")) })
                case .airway:
                    AirwayGuideView(onOpen: { openURL($0) }, onOpenCard: { push(RefRoute.quickref("asa-difficult-airway")) })
                case .valves:
                    ValveGraderView(onOpen: { openURL($0) }, onOpenTable: { push(RefRoute.quickref("ase-valve-severity")) })
                case .intervention:
                    ValveInterventionView(onOpen: { openURL($0) }, onOpenCard: { push(RefRoute.quickref("acc-aha-valve-intervention")) })
                case .ponv:
                    PONVView(onOpen: { openURL($0) }, onOpenCard: { push(RefRoute.quickref("ponv-consensus")) })
                case .chamber:
                    ChamberQuantView(onOpen: { openURL($0) })
                case .diastolic:
                    DiastolicView(onOpen: { openURL($0) })
                case .acls:
                    AclsView(onOpen: { openURL($0) })
                case .abg:
                    AbgView(onOpen: { openURL($0) })
                case .obEmergency:
                    ObEmergencyView(onOpen: { openURL($0) })
                case .regionalFinder:
                    RegionalFinderView(onOpen: { openURL($0) }, onOpenBlocks: { push(RefRoute.blocks) })
                case .blocks:
                    BlocksView(onOpen: { openURL($0) })
                case .neuraxialGuide:
                    NeuraxialGuideView(onOpen: { openURL($0) })
                case .mtp:
                    MtpView(onOpen: { openURL($0) })
                case .tee:
                    TeeCompanionView(onOpen: { openURL($0) }, onOpenTool: { push($0) })
                case .mcs:
                    McsView(onOpen: { openURL($0) })
                case .caseTimers:
                    CaseTimersView(inSheet: false)
                case .prophylaxis:
                    if refs.prophylaxis != nil {
                        SurgicalProphylaxisView(caseBound: caseBound, onOpen: { openURL($0) })
                    } else if let ref = refs.quickref(IntraopAntibiotic.referenceID) {
                        QuickRefView(ref: ref, onOpen: { openURL($0) })
                    } else {
                        ContentUnavailableView("Not available offline yet", systemImage: "wifi.slash", description: Text("This reference arrives with the next refresh."))
                    }
                case .folder(let f):
                    if let path { FolderView(folder: f, path: path) }
                }
    }
}
