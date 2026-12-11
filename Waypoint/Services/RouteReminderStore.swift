import Foundation
import UserNotifications

struct ScheduledRoute: Codable, Equatable, Identifiable {
    let id: UUID
    let origin: SelectedCoordinate
    let destination: SelectedCoordinate
    let mode: String
    let departure: Date
    var carMinimum: Double? = nil
    var carMaximum: Double? = nil
    var stops: [SelectedCoordinate]? = nil
    var automaticSpeed: Bool? = nil
    var studio: StudioRoute? = nil
}

@MainActor
enum RouteReminderStore {
    private static let key = "waypoint.scheduledRoute.v1"
    private static let prefix = "app.waypoint.route-reminder."
    static var current: ScheduledRoute? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ScheduledRoute.self, from: data)
    }

    static func schedule(_ route: ScheduledRoute) async throws {
        let center = UNUserNotificationCenter.current()
        guard route.departure > Date() else {
            throw ReminderError.message("Selecciona una hora futura.")
        }
        let alerts = UserDefaults.standard.object(forKey: "route.departureAlert") as? Bool ?? true
        if alerts {
            let allowed = try await center.requestAuthorization(options: [.alert, .sound])
            guard allowed else { throw ReminderError.message("Activa las notificaciones de Waypoint en Ajustes o desactiva el aviso de salida.") }
        }
        let content = UNMutableNotificationContent()
        content.title = "Ruta programada"
        content.body = "Abre Waypoint para iniciar tu ruta de prueba de ubicación."
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: prefix + route.id.uuidString,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, route.departure.timeIntervalSinceNow), repeats: false)
        )
        let encoded = try JSONEncoder().encode(route)
        if alerts { try await center.add(request) }
        if let old = current {
            center.removePendingNotificationRequests(withIdentifiers: [prefix + old.id.uuidString])
            center.removeDeliveredNotifications(withIdentifiers: [prefix + old.id.uuidString])
        }
        UserDefaults.standard.set(encoded, forKey: key)
    }

    static func cancel(_ id: UUID) {
        guard current?.id == id else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [prefix + id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [prefix + id.uuidString])
        UserDefaults.standard.removeObject(forKey: key)
    }
}

private enum ReminderError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}
