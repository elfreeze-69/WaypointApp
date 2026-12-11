import AppIntents
import Foundation

struct OpenWaypointRouteIntent: AppIntent {
    static var title: LocalizedStringResource = "Preparar ruta de Waypoint"
    static var description = IntentDescription("Abre una ruta guardada para revisarla antes de iniciar la prueba.")
    static var openAppWhenRun = true

    @Parameter(title: "Nombre de ruta")
    var routeName: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let route = RouteStudioStore.shared.match(routeName) else {
            return .result(dialog: "No encontré esa ruta guardada en Waypoint.")
        }
        RouteStudioStore.shared.request(route)
        return .result(dialog: "He preparado la ruta. Revisa el recorrido en Waypoint.")
    }
}

struct OpenWaypointPlannerIntent: AppIntent {
    static var title: LocalizedStringResource = "Abrir planificador"
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        RouteStudioStore.shared.openPlanner = true
        return .result()
    }
}

struct WaypointShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenWaypointRouteIntent(), phrases: ["Prepara una ruta en \(.applicationName)", "Abre una ruta en \(.applicationName)"], shortTitle: "Preparar ruta", systemImageName: "map")
        AppShortcut(intent: OpenWaypointPlannerIntent(), phrases: ["Abre el planificador de \(.applicationName)"], shortTitle: "Planificador", systemImageName: "point.topleft.down.to.point.bottomright.curvepath")
    }
}
