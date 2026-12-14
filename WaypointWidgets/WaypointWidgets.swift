import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct WaypointWidgets: WidgetBundle {
    var body: some Widget { RouteActivityWidget() }
}

struct RouteActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RouteActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Waypoint", systemImage: "map.fill").font(.headline)
                    Spacer()
                    Text(context.isStale ? "Sin verificar" : context.state.status).font(.caption)
                }
                ProgressView(value: context.state.progress)
                HStack {
                    Text(context.attributes.mode)
                    Spacer()
                    Text(String(format: "%.1f km/h", context.state.speed)).monospacedDigit()
                    Spacer()
                    Text(String(format: "%.1f km", context.state.remainingMeters / 1000)).monospacedDigit()
                }
                .font(.subheadline)
                HStack {
                    if context.state.status == "Ruta pausada" {
                        Button(intent: ResumeWaypointRouteIntent()) { Label("Reanudar", systemImage: "play.fill") }
                    } else if context.state.status != "Ruta finalizada" && !context.isStale {
                        Button(intent: PauseWaypointRouteIntent()) { Label("Pausar", systemImage: "pause.fill") }
                    }
                    Link(destination: URL(string: "waypoint-pairing-c7f2e8b4://route/review")!) {
                        Label("Abrir controles", systemImage: "slider.horizontal.3")
                    }
                }.font(.caption).buttonStyle(.bordered)
            }
            .padding()
            .widgetURL(URL(string: "waypoint-pairing-c7f2e8b4://route/review"))
            .activityBackgroundTint(.black.opacity(0.75))
            .activitySystemActionForegroundColor(.white)
            .foregroundStyle(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Waypoint", systemImage: "map.fill")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(String(format: "%.1f km/h", context.state.speed)).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack {
                        ProgressView(value: context.state.progress)
                        Text(context.isStale ? "Sin verificar" : context.state.status).font(.caption)
                    }
                }
            } compactLeading: {
                Image(systemName: "map.fill")
            } compactTrailing: {
                Text(String(format: "%.0f%%", context.state.progress * 100)).monospacedDigit()
            } minimal: {
                Image(systemName: "map.fill")
            }.widgetURL(URL(string: "waypoint-pairing-c7f2e8b4://route/review"))
        }
    }
}
