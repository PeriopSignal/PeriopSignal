import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Controls (Control Center, the lock screen's corners, the Action button; iOS 18)

@available(iOS 18.0, *)
private func control(_ tool: EmergencyTool) -> some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "org.periopsignal.control." + tool.rawValue) {
        ControlWidgetButton(action: OpenEmergencyTool(target: tool)) {
            Label(tool.short, systemImage: tool.symbol)
        }
    }
}

@available(iOS 18.0, *)
struct AclsControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.acls).displayName("ACLS").description("Opens ACLS with the code clock running.") }
}

@available(iOS 18.0, *)
struct MtpControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.mtp).displayName("Massive Transfusion").description("Opens the massive transfusion tally.") }
}

@available(iOS 18.0, *)
struct LastControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.last).displayName("Local Anesthetic Toxicity").description("Opens the LAST checklist.") }
}

@available(iOS 18.0, *)
struct MhControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.mh).displayName("Malignant Hyperthermia").description("Opens the MH checklist.") }
}

// MARK: - Widgets

struct EmergencyWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Emergency tool"
    static let description = IntentDescription("The tool this widget opens.")

    @Parameter(title: "Tool", default: .acls)
    var tool: EmergencyTool

    init() {}
}

struct EmergencyEntry: TimelineEntry {
    var date = Date()
    var tool: EmergencyTool = .acls
}

struct EmergencyProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> EmergencyEntry { EmergencyEntry() }
    func snapshot(for configuration: EmergencyWidgetIntent, in context: Context) async -> EmergencyEntry { EmergencyEntry(tool: configuration.tool) }
    func timeline(for configuration: EmergencyWidgetIntent, in context: Context) async -> Timeline<EmergencyEntry> {
        Timeline(entries: [EmergencyEntry(tool: configuration.tool)], policy: .never)
    }
}

/// One tool: round on the lock screen, small on the home screen. Touch and hold to choose another.
struct EmergencyToolWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "PeriopSignalEmergencyTool", intent: EmergencyWidgetIntent.self, provider: EmergencyProvider()) { entry in
            EmergencyToolWidgetView(tool: entry.tool)
        }
        .configurationDisplayName("Emergency tool")
        .description("Opens one emergency tool. Edit the widget to choose which.")
        .supportedFamilies([.accessoryCircular, .systemSmall])
    }
}

struct EmergencyStaticProvider: TimelineProvider {
    func placeholder(in context: Context) -> EmergencyEntry { EmergencyEntry() }
    func getSnapshot(in context: Context, completion: @escaping (EmergencyEntry) -> Void) { completion(EmergencyEntry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<EmergencyEntry>) -> Void) {
        completion(Timeline(entries: [EmergencyEntry()], policy: .never))
    }
}

/// All four, on the home screen.
struct EmergencyGridWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PeriopSignalEmergencyGrid", provider: EmergencyStaticProvider()) { _ in
            EmergencyGridWidgetView()
        }
        .configurationDisplayName("Emergency tools")
        .description("ACLS, massive transfusion, local anesthetic toxicity and malignant hyperthermia.")
        .supportedFamilies([.systemMedium])
    }
}
