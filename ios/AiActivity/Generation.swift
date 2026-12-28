// Both targets share this type. Do not add prompts, responses, account or chat IDs.
import ActivityKit
import Foundation

@available(iOS 16.2, *)
struct NavoGeneration: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let startedAt: Date
    }
    let label: String
}

#if NAVO_ACTIVITY_WIDGET
import SwiftUI
import WidgetKit

@main
struct GenerationWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NavoGeneration.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.title2).foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Navo AI").font(.headline)
                    Text(verbatim:context.attributes.label).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if context.isStale {
                    Image(systemName: "clock.badge.exclamationmark")
                        .foregroundStyle(.secondary)
                } else {
                    Text(context.state.startedAt,style:.timer)
                        .monospacedDigit().multilineTextAlignment(.trailing).frame(width:80)
                }
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Navo AI",systemImage:"sparkles").foregroundStyle(.blue)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.startedAt,style:.timer).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(verbatim:context.attributes.label)
                }
            } compactLeading: {
                Image(systemName:"sparkles").foregroundStyle(.blue)
            } compactTrailing: {
                Text(context.state.startedAt,style:.timer).monospacedDigit().frame(width:46)
            } minimal: {
                Image(systemName:"sparkles").foregroundStyle(.blue)
            }
        }
    }
}
#else
enum GenerationStatus {
    static var packaged: Bool {
        if #available(iOS 16.2, *), let plugins=Bundle.main.builtInPlugInsURL {
            return FileManager.default.fileExists(atPath: plugins.appendingPathComponent("NavoActivity.appex").path)
        }
        return false
    }
    static var active: Bool {
        guard #available(iOS 16.2, *), packaged else { return false }
        return Activity<NavoGeneration>.activities.contains { $0.activityState == .active }
    }
    static var enabled: Bool {
        guard #available(iOS 16.2, *), packaged else { return false }
        return ActivityAuthorizationInfo().areActivitiesEnabled
    }
    // Accessed only on the main queue. A new reply may begin before
    // ActivityKit has finished removing the previous lock-screen card.
    private static var ending = Set<String>()
    private static var requestedLabel: String?
    static private(set) var startFailed = false

    static func retryIfNeeded() {
        if startFailed, let label = requestedLabel { update(enabled: true, label: label) }
    }

    static func update(enabled: Bool, label: String = "Navo AI") {
        guard #available(iOS 16.2, *), packaged else { return }
        requestedLabel = enabled ? label : nil
        let entries = Activity<NavoGeneration>.activities
        if !enabled {
            startFailed = false
            for entry in entries where ending.insert(entry.id).inserted {
                Task { @MainActor in
                    await entry.end(nil, dismissalPolicy: .immediate)
                    ending.remove(entry.id)
                    if ending.isEmpty, let next = requestedLabel {
                        update(enabled: true, label: next)
                    }
                }
            }
            return
        }
        guard ending.isEmpty, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard !entries.contains(where: { $0.activityState == .active || $0.activityState == .stale }) else {
            startFailed = false
            return
        }
        let now = Date()
        let content = ActivityContent(state: NavoGeneration.ContentState(startedAt: now),
                                      staleDate: now.addingTimeInterval(600))
        do {
            _ = try Activity.request(attributes: NavoGeneration(label: label), content: content, pushType: nil)
            startFailed = false
        } catch {
            startFailed = true
        }
    }
}
#endif
