import AppIntents
import Foundation
import Observation

// The four emergency tools that open in one step from outside the app (1.14): Control Center, the lock screen, the Action
// button, Siri, the home-screen icon and a widget. In the app and in the widget extension, because the system runs a
// control's intent only when both have it.

enum EmergencyTool: String, AppEnum, CaseIterable, Identifiable {
    case acls, mtp, last, mh

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Emergency tool"
    static let caseDisplayRepresentations: [EmergencyTool: DisplayRepresentation] = [
        .acls: "ACLS",
        .mtp: "Massive Transfusion",
        .last: "Local Anesthetic Toxicity",
        .mh: "Malignant Hyperthermia",
    ]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .acls: return "ACLS"
        case .mtp: return "Massive Transfusion"
        case .last: return "Local Anesthetic Toxicity"
        case .mh: return "Malignant Hyperthermia"
        }
    }

    /// For a control or a round widget.
    var short: String {
        switch self {
        case .acls: return "ACLS"
        case .mtp: return "MTP"
        case .last: return "LAST"
        case .mh: return "MH"
        }
    }

    /// The same symbols as the Emergency folder.
    var symbol: String {
        switch self {
        case .acls: return "waveform.path.ecg"
        case .mtp: return "drop.fill"
        case .last: return "cross.vial"
        case .mh: return "thermometer.high"
        }
    }

    /// The tool's key on the Reference tab (RefRoute).
    var routeKey: String {
        switch self {
        case .acls: return "acls"
        case .mtp: return "mtp"
        case .last: return "quickref:asra-last"
        case .mh: return "quickref:mhaus-mh"
        }
    }

    /// What a widget opens.
    var url: URL { URL(string: "periopsignal://emergency/" + rawValue)! }
}

/// A tool asked for from outside the app, until RootView opens it.
@MainActor
@Observable
final class EmergencyRequest {
    static let shared = EmergencyRequest()
    var tool: EmergencyTool?
}

/// An OpenIntent: the system brings the app forward and runs it there.
struct OpenEmergencyTool: OpenIntent {
    static let title: LocalizedStringResource = "Open an emergency tool"
    static let description = IntentDescription("Opens ACLS, massive transfusion, local anesthetic toxicity or malignant hyperthermia.")

    @Parameter(title: "Tool")
    var target: EmergencyTool

    init() {}
    init(target: EmergencyTool) { self.target = target }

    @MainActor
    func perform() async throws -> some IntentResult {
        EmergencyRequest.shared.tool = target
        return .result()
    }
}
