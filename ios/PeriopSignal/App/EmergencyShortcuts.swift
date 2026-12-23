import AppIntents
import SwiftUI
import UIKit

/// Siri, Spotlight, the Shortcuts app and the Action button: one ready-made shortcut per emergency tool, nothing to set up.
struct EmergencyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenEmergencyTool(target: .acls),
                    phrases: ["Open ACLS in \(.applicationName)", "Start a code in \(.applicationName)"],
                    shortTitle: "ACLS", systemImageName: "waveform.path.ecg")
        AppShortcut(intent: OpenEmergencyTool(target: .mtp),
                    phrases: ["Open massive transfusion in \(.applicationName)", "Start MTP in \(.applicationName)"],
                    shortTitle: "Massive Transfusion", systemImageName: "drop.fill")
        AppShortcut(intent: OpenEmergencyTool(target: .last),
                    phrases: ["Open local anesthetic toxicity in \(.applicationName)", "Open lipid rescue in \(.applicationName)"],
                    shortTitle: "Local Anesthetic Toxicity", systemImageName: "cross.vial")
        AppShortcut(intent: OpenEmergencyTool(target: .mh),
                    phrases: ["Open malignant hyperthermia in \(.applicationName)", "Open MH in \(.applicationName)"],
                    shortTitle: "Malignant Hyperthermia", systemImageName: "thermometer.high")
    }
}

/// The actions under the app's icon on the home screen (Info.plist, UIApplicationShortcutItems).
enum HomeQuickAction {
    static let prefix = "org.periopsignal.emergency."

    static func tool(_ type: String) -> EmergencyTool? {
        guard type.hasPrefix(prefix) else { return nil }
        return EmergencyTool(rawValue: String(type.dropFirst(prefix.count)))
    }

    @MainActor @discardableResult
    static func open(_ item: UIApplicationShortcutItem?) -> Bool {
        guard let item, let tool = tool(item.type) else { return false }
        EmergencyRequest.shared.tool = tool
        return true
    }
}

final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem) async -> Bool {
        HomeQuickAction.open(shortcutItem)
    }
}

/// Opens a tool asked for from outside the app, over whatever was on screen.
struct EmergencyWatch: ViewModifier {
    @Environment(Router.self) private var router
    /// The terms are still to be accepted: their cover stays, and the tool is behind it once they are.
    var gated: Bool

    func body(content: Content) -> some View {
        content.onChange(of: EmergencyRequest.shared.tool, initial: true) { _, tool in
            guard let tool else { return }
            EmergencyRequest.shared.tool = nil
            if !gated { Self.dismissSheets() }
            if tool == .acls { AclsStore.shared.startIfEnded() }
            router.open(tool)
        }
    }

    /// A sheet, a web page or an alert left open would cover the tool.
    @MainActor private static func dismissSheets() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for w in scene.windows where w.rootViewController?.presentedViewController != nil {
                w.rootViewController?.dismiss(animated: false)
            }
        }
    }
}
