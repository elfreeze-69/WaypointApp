import ActivityKit
import Foundation

@MainActor
final class RouteLiveActivity {
    static let shared = RouteLiveActivity()
    private var activity: Activity<RouteActivityAttributes>?
    private var lastUpdate = Date.distantPast

    func start(mode: String, total: Double, waiting: Bool = false) async {
        if let old = activity {
            activity = nil
            await old.end(nil, dismissalPolicy: .immediate)
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = RouteActivityAttributes.ContentState(progress: 0, speed: 0, remainingMeters: total, status: waiting ? "Esperando en origen" : "Ruta activa")
        do {
            activity = try Activity.request(attributes: RouteActivityAttributes(mode: mode),
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(30)), pushType: nil)
            lastUpdate = .distantPast
        } catch { activity = nil }
    }

    func update(distance: Double, total: Double, speed: Double, waiting: Bool = false, force: Bool = false, status: String? = nil) async {
        guard let activity, force || Date().timeIntervalSince(lastUpdate) >= 5 else { return }
        lastUpdate = Date()
        let state = RouteActivityAttributes.ContentState(progress: min(1, max(0, distance / max(total, 1))),
            speed: speed, remainingMeters: max(0, total - distance), status: status ?? (waiting ? "Esperando en origen" : "Ruta activa"))
        await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(30)))
    }

    func finish(completed: Bool) async {
        guard let current = activity else { return }
        var state = current.content.state
        state.speed = 0
        state.status = completed ? "Ruta finalizada" : "Ruta pausada"
        if completed {
            activity = nil
            state.progress = 1; state.remainingMeters = 0
            await current.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .default)
        } else {
            await current.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(300)))
        }
    }

    func clearStaleActivities() async {
        for existing in Activity<RouteActivityAttributes>.activities where existing.id != activity?.id {
            var state = existing.content.state
            state.status = "Ruta no verificada"
            state.speed = 0
            await existing.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
        }
    }
}
