import CoreSpotlight
import SwiftUI
import UserNotifications

@main
struct PeriopSignalApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var preferences: Preferences
    @State private var store: PostStore
    @State private var speech: SpeechPlayer
    @State private var saved: SavedStore
    @State private var readMarks: ReadStore
    @State private var account: AccountStore
    @State private var router = Router()
    @State private var refs: ReferenceStore
    @State private var paperNotes: PaperNotes
    @State private var favorites: FavoritesStore
    @State private var patient: PatientStore
    @State private var inbox = PatientInbox()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("ps.appearance") private var appearance: Appearance = .dark

    /// The saved appearance. A screenshot run's -ps.forceAppearance light|dark applies to that launch only and is
    /// never saved, so the next launch's appearance comes from its own arguments.
    private var launchAppearance: Appearance {
        #if DEBUG
        if let forced = Appearance(rawValue: LaunchSeed.string("ps.forceAppearance")) { return forced }
        #endif
        return appearance
    }

    init() {
        #if DEBUG
        // Screenshot runs: the CI waits for a page this launch opens (ShotReady).
        ShotReady.begin()
        #endif
        // Earlier versions kept the last patient weight and age in settings; those keys are removed. My Patient keeps
        // its one record in a protected file instead (PatientStore), until the user clears it.
        PatientHandoff.purgeStoredPatientValues()
        PatientInbox.purgeLeftovers()
        let prefs = Preferences()
        let postStore = PostStore()
        postStore.preferences = prefs
        _preferences = State(initialValue: prefs)
        _store = State(initialValue: postStore)
        let player = SpeechPlayer()
        player.rate = Float(prefs.speechRate)
        player.preferences = prefs
        _speech = State(initialValue: player)
        let s = SavedStore(), r = ReadStore(), f = FavoritesStore(), n = PaperNotes()
        _saved = State(initialValue: s); _readMarks = State(initialValue: r); _favorites = State(initialValue: f); _paperNotes = State(initialValue: n)
        _account = State(initialValue: AccountStore(saved: s, read: r, favorites: f, notes: n))
        // Made here, not on first use: a button on a timer's notification can start the app with nothing on screen.
        let references = ReferenceStore(), cases = PatientStore()
        _refs = State(initialValue: references)
        _patient = State(initialValue: cases)
        CaseTimerNotifier.shared.store = cases
        CaseTimerNotifier.shared.refs = references
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(saved)
                .environment(readMarks)
                .environment(speech)
                .environment(preferences)
                .environment(router)
                .environment(refs)
                .environment(favorites)
                .environment(patient)
                .environment(patient.log)
                .environment(paperNotes)
                .environment(account)
                .environment(inbox)
                .preferredColorScheme(launchAppearance.colorScheme)
                .tint(PS.accent)
                .onOpenURL { url in
                    // A patient a colleague sent (AirDrop or Messages) opens My Patient, which asks before taking it.
                    // 1.12: a patient link (AirDrop, opt-in) holds the patient, so IncomingURL takes it before the router.
                    IncomingURL.handle(url, inbox: inbox, router: router)
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let id = SpotlightIndexer.postID(from: activity) { router.open(postID: id) }
                }
                .onReceive(NotificationCenter.default.publisher(for: AppDelegate.openPostNotification)) { note in
                    if let id = note.userInfo?["postID"] as? String { router.open(postID: id) }
                    else if let id = (note.userInfo?["timerCase"] as? String).flatMap(UUID.init(uuidString:)), patient.cases.contains(where: { $0.id == id }) {
                        // A case timer: that case's timers, where it is logged.
                        patient.selectCase(id)
                        router.selectedTab = .reference
                        router.pendingRefRoute = .caseTimers
                    }
                    else if let tab = note.userInfo?["tab"] as? String {
                        if tab == "saved" { router.showSaved() }
                        else if let t = Router.Tab(rawValue: tab == "guidelines" ? "reference" : tab) { router.selectedTab = t }
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        patient.refresh()
                        CaseTimerNotifier.shared.performQueued()
                        CaseTimerNotifier.shared.sync(book: patient.book, data: refs.caseTimers)
                        Task { await store.refreshIfStale() }
                        Task { await refs.refreshIfStale() }
                    } else {
                        // The last edit is written now, not after its short wait: the phone may lock, and the file with it.
                        patient.flush()
                    }
                }
                // Case timers of every open case, as notifications and the lock-screen countdown.
                .onChange(of: patient.book) { _, book in CaseTimerNotifier.shared.sync(book: book, data: refs.caseTimers) }
                .onChange(of: refs.caseTimers) { _, data in CaseTimerNotifier.shared.sync(book: patient.book, data: data) }
        }
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, dark, light
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "System"
        case .dark: return "Night shift"
        case .light: return "Day"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

/// Navigation requests from widgets, notifications, Spotlight and links (periopsignal://post/<id>).
@MainActor
@Observable
final class Router {
    var pendingPostID: String?
    var selectedTab: Tab = .feed
    /// Presents the welcome screen (topics and alerts) from More or a link.
    var showWelcome = false
    /// A calculator or quick reference to open on the Reference tab (links, Spotlight, debug launches).
    var pendingRefRoute: RefRoute?
    /// Set to open the saved posts, which live under More.
    var openSaved = false

    enum Tab: String, Hashable { case feed, patient, reference, more }

    init() {
        #if DEBUG
        // Screenshot runs open on their tab from the first frame. RootView's launch task sets it too, but a slow first
        // launch in the simulator can hold that task back past the screenshot, which then shows the Feed.
        switch UserDefaults.standard.string(forKey: "ps.tab") {
        case "patient": selectedTab = .patient
        case "about", "more": selectedTab = .more
        case "guidelines", "reference": selectedTab = .reference
        default: break
        }
        if let r = UserDefaults.standard.string(forKey: "ps.ref"), !r.isEmpty { selectedTab = .reference }
        #endif
    }

    func showSaved() {
        selectedTab = .more
        openSaved = true
    }

    /// An emergency tool asked for from outside the app (EmergencyWatch).
    func open(_ tool: EmergencyTool) {
        guard let route = RefRoute(key: tool.routeKey) else { return }
        showWelcome = false
        selectedTab = .reference
        pendingRefRoute = route
    }

    func open(postID: String) {
        selectedTab = .feed
        pendingPostID = postID
    }

    func handle(_ url: URL) {
        guard url.scheme?.lowercased() == "periopsignal" else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.host?.lowercased() {
        case "post":
            if let id = parts.first { open(postID: id) }
        case "saved": showSaved()
        case "emergency":
            // periopsignal://emergency/acls: the widgets.
            EmergencyRequest.shared.tool = parts.first.flatMap { EmergencyTool(rawValue: $0) }
        case "patient", "mypatient": selectedTab = .patient
        case "guidelines", "reference": selectedTab = .reference
        case "calculator", "score", "tool":
            // periopsignal://tool/valves, periopsignal://score/rcri, periopsignal://calculator/peds
            selectedTab = .reference
            if let id = parts.first {
                pendingRefRoute = id == "pediatric" ? .peds : (RefRoute(key: id) ?? RefRoute(key: parts.joined(separator: ":")) ?? .score(id))
            }
        case "quickref", "ref":
            selectedTab = .reference
            if let id = parts.first { pendingRefRoute = .quickref(id) }
        case "more", "about", "settings": selectedTab = .more
        case "welcome", "topics":
            showWelcome = true
        default: selectedTab = .feed
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static let openPostNotification = Notification.Name("ps.openPost")

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        PushBridge.configure()
        UNUserNotificationCenter.current().delegate = self
        CaseTimerNotifier.registerButtons()
        NotificationManager.shared.registerBackgroundTask()
        NotificationManager.shared.scheduleRefresh()
        if NotificationManager.shared.enabled {
            application.registerForRemoteNotifications()
        }
        return true
    }

    /// The actions under the app's icon: one it was opened with comes here, one chosen later goes to the scene's delegate.
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        HomeQuickAction.open(options.shortcutItem)
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowApplication { c.delegateClass = QuickActionSceneDelegate.self }
        return c
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushBridge.didRegister(deviceToken: deviceToken)
        NotificationManager.shared.syncTopics()
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Expected on the simulator and when the push entitlement is missing; background refresh still works.
    }

    // Show notifications while the app is in the foreground too.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let title = response.notification.request.content.title, category = response.notification.request.content.categoryIdentifier
        if let asked = await CaseTimerNotifier.request(action: response.actionIdentifier, text: (response as? UNTextInputNotificationResponse)?.userText, info: info) {
            if let q = asked.request { await CaseTimerNotifier.shared.perform(q, title: title, category: category) }
            else if let problem = asked.problem { await CaseTimerNotifier.shared.tell("Not logged. " + problem, title: title) }
            return
        }
        if let id = info["postID"] as? String {
            NotificationCenter.default.post(name: Self.openPostNotification, object: nil, userInfo: ["postID": id])
        } else if let tab = info["tab"] as? String {
            var u: [String: String] = ["tab": tab]
            if let c = info["timerCase"] as? String { u["timerCase"] = c }
            NotificationCenter.default.post(name: Self.openPostNotification, object: nil, userInfo: u)
        }
    }
}
