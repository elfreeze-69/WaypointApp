import Foundation
import FoundationModels
import MapKit

struct IntelligenceMessage: Codable, Identifiable {
    var id = UUID()
    var user: Bool
    var text: String
}
struct IntelligenceThread: Codable, Identifiable {
    var id = UUID()
    var title = "Nueva conversación"
    var messages: [IntelligenceMessage] = []
    var routeID: UUID?
}

@available(iOS 26.0, *)
@Generable
struct IntelligenceIntent {
    @Guide(description: "One of: route, status, help. Never start or stop a simulation.")
    var action: String
    @Guide(description: "Exact saved route name, empty if unknown")
    var routeName: String
    @Guide(description: "Origin address or place, empty if unknown")
    var origin: String
    @Guide(description: "Destination address or place, empty if unknown")
    var destination: String
    @Guide(description: "A pie, Bicicleta or Coche; empty if unspecified")
    var transport: String
    @Guide(description: "Arrival time HH:mm, or empty")
    var arrival: String
    @Guide(description: "Departure time HH:mm, or empty")
    var departure: String
}

@MainActor
enum IntelligenceEngine {
    struct Result {
        var message: String
        var request: StudioRequest?
    }
    static var available: Bool {
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        return false
    }
    static func parse(_ text: String, previous: UUID?, context: String = "") async -> Result {
        let store = RouteStudioStore.shared
        let normalized = RouteStudioStore.normalize(text)
        var plan = store.match(text)
        if plan == nil, let previous, normalized.contains("ruta") || normalized.contains("llegar") || normalized.contains("salida") {
            plan = store.routes.first { $0.id == previous }
        }
        var arrival: Date?
        var departure: Date?
        if let time = readTime(text) {
            if normalized.contains("llegar") || normalized.contains("llegada") { arrival = time }
            else { departure = time }
        }
        if normalized.contains("estado") {
            return Result(message: "Consulta el indicador de sesión en Mapa y el centro de diagnóstico en Ajustes.")
        }
        if let plan {
            return Result(message: "Ruta guardada encontrada: " + plan.name + ". Revisa el itinerario y confirma en el planificador.", request: StudioRequest(plan: plan, arrival: arrival, departure: departure, arm: arrival != nil || departure != nil))
        }
        if #available(iOS 26.0, *), available {
            do {
                let model = LanguageModelSession(instructions: "Interpreta instrucciones de planificación de pruebas de ubicación en español. No afirmes que se han ejecutado. Extrae solo datos indicados, no inventes direcciones ni horas. Devuelve campos vacíos cuando falten.")
                let names = store.routes.map(\.name).joined(separator: ", ")
                let response = try await model.respond(to: "Rutas guardadas: " + names + "\nContexto reciente: " + String(context.suffix(1500)) + "\nPetición: " + text, generating: IntelligenceIntent.self)
                let intent = response.content
                if intent.action == "route" {
                    let start = readTime(intent.departure) ?? departure
                    let end = readTime(intent.arrival) ?? arrival
                    if let saved = store.routes.first(where: { RouteStudioStore.normalize($0.name) == RouteStudioStore.normalize(intent.routeName) }) {
                        return Result(message: "He encontrado " + saved.name + ". Confirma los datos antes de preparar la ruta.", request: StudioRequest(plan: saved, arrival: end, departure: start, arm: start != nil || end != nil))
                    }
                    if !intent.origin.isEmpty, !intent.destination.isEmpty {
                        let from = try await locate(intent.origin)
                        let to = try await locate(intent.destination)
                        guard from != to else { return Result(message: "El origen y el destino coinciden.") }
                        let mode = ["A pie","Bicicleta","Coche"].contains(intent.transport) ? intent.transport : "A pie"
                        let new = StudioRoute(name: intent.origin + " – " + intent.destination, origin: from, destination: to, mode: mode)
                        return Result(message: "He encontrado ubicaciones candidatas. Revisa los marcadores y el transporte antes de iniciar la prueba.", request: StudioRequest(plan: new, arrival: end, departure: start, arm: start != nil || end != nil))
                    }
                }
            } catch {
                return Result(message: "No he podido interpretar o localizar ese itinerario. Prueba con una ruta guardada y una hora en formato 14:15.")
            }
        }
        return Result(message: "Indica el nombre exacto de una ruta guardada, por ejemplo «Programa Instituto–Casa para llegar a las 14:15». Para crear rutas nuevas con lenguaje natural, activa Apple Intelligence si está disponible.")
    }
    private static func locate(_ value: String) async throws -> SelectedCoordinate {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = value
        let response = try await MKLocalSearch(request: request).start()
        guard let item = response.mapItems.first else { throw DeviceBridgeError.message("Lugar no encontrado") }
        return SelectedCoordinate(item.placemark.coordinate)
    }
    static func readTime(_ value: String) -> Date? {
        guard let regex = try? NSRegularExpression(pattern: #"(?<!\d)([01]?\d|2[0-3])[:.]([0-5]\d)(?!\d)"#),
            let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
            let h = Range(match.range(at: 1), in: value), let m = Range(match.range(at: 2), in: value),
            let hour = Int(value[h]), let minute = Int(value[m]) else { return nil }
        let now = Date()
        return Calendar.current.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute), matchingPolicy: .nextTime)
    }
}
