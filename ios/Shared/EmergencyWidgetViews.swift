import SwiftUI
import WidgetKit

/// Drawn by the widget extension, and by the app's screenshot screen.
struct EmergencyToolWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var tool: EmergencyTool

    var body: some View {
        Group {
            if family == .accessoryCircular {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Image(systemName: tool.symbol).font(.system(size: 17, weight: .semibold))
                        Text(tool.short).font(.system(size: 11, weight: .bold)).minimumScaleFactor(0.7).lineLimit(1)
                    }
                }
                .containerBackground(for: .widget) { Color.clear }
            } else {
                EmergencyTile(tool: tool, large: true)
                    .containerBackground(for: .widget) { Color(hex: "111722") }
            }
        }
        .widgetURL(tool.url)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tool.title)
    }
}

struct EmergencyGridWidgetView: View {
    private let rows: [[EmergencyTool]] = [[.acls, .mtp], [.last, .mh]]

    var body: some View {
        VStack(spacing: 8) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(row) { tool in
                        Link(destination: tool.url) {
                            EmergencyTile(tool: tool)
                                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
        }
        .containerBackground(for: .widget) { Color(hex: "111722") }
    }
}

private struct EmergencyTile: View {
    var tool: EmergencyTool
    var large = false

    var body: some View {
        VStack(alignment: .leading, spacing: large ? 8 : 4) {
            Image(systemName: tool.symbol)
                .font(.system(size: large ? 30 : 18, weight: .semibold))
                .foregroundStyle(PS.coral)
            // The full name does not fit a quarter of the widget; a cut name is no use in an emergency.
            Text(large ? tool.title : tool.short)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(large ? 2 : 1).minimumScaleFactor(0.8)
                .accessibilityLabel(tool.title)
        }
        .padding(large ? 0 : 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
