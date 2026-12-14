import AppIntents
import Foundation

@MainActor
enum RouteControlBridge {
    static var pause: (() -> Bool)?
    static var resume: (() -> Bool)?
}

struct PauseWaypointRouteIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Pausar ruta de Waypoint"
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard RouteControlBridge.pause?() == true else {
            return .result(dialog: "No hay una ruta activa disponible. Abre Waypoint.")
        }
        return .result(dialog: "Pausa solicitada.")
    }
}

struct ResumeWaypointRouteIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Reanudar ruta de Waypoint"
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard RouteControlBridge.resume?() == true else {
            return .result(dialog: "Abre Waypoint y comprueba la sesión antes de reanudar.")
        }
        return .result(dialog: "Reanudación solicitada.")
    }
}
