import Foundation
import Combine

enum RouteFinishAction: String, Codable, CaseIterable, Identifiable {
    case keep = "Mantener destino"
    case stop = "Restaurar GPS real"
    case returnHome = "Volver al origen"
    var id: String { rawValue }
}

struct StudioRoute: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var symbol = "map.fill"
    var color = "Azul"
    var origin: SelectedCoordinate
    var destination: SelectedCoordinate
    var stops: [SelectedCoordinate] = []
    var waits: [Int] = []
    var mode = "A pie"
    var automatic = true
    var carMinimum = 30.0
    var carMaximum = 50.0
    var finish: RouteFinishAction = .keep
    var returnWait = 0
    var alternative = 0

    var valid: Bool {
        origin.isValid && destination.isValid && stops.count <= 8 &&
        stops.allSatisfy(\.isValid) && (origin != destination || !stops.isEmpty)
    }
}

struct StudioRun: Codable, Identifiable {
    var id = UUID()
    var plan: StudioRoute
    var date = Date()
    var distance: Double
    var seconds: Double
}

struct StudioEvent: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var text: String
}

struct StudioRequest: Identifiable {
    var id = UUID()
    var plan: StudioRoute
    var arrival: Date?
    var departure: Date?
    var arm = false
}

struct StudioStopMarker: Codable, Equatable {
    var distance: Double
    var minutes: Int
}

@MainActor
final class RouteStudioStore: ObservableObject {
    static let shared = RouteStudioStore()
    @Published private(set) var routes: [StudioRoute] = []
    @Published private(set) var history: [StudioRun] = []
    @Published private(set) var events: [StudioEvent] = []
    @Published var pending: StudioRequest?
    @Published var openPlanner = false
    @Published var selectedPlace: SelectedCoordinate?

    private init() {
        routes = load("studio.routes")
        history = load("studio.history")
        events = load("studio.events")
    }

    private func load<T: Decodable>(_ key: String) -> [T] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }
    private func write<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func save(_ plan: StudioRoute) {
        guard plan.valid, !plan.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        routes.removeAll { $0.id == plan.id }
        routes.insert(plan, at: 0)
        write(routes, key: "studio.routes")
    }
    func remove(_ id: UUID) {
        routes.removeAll { $0.id == id }
        write(routes, key: "studio.routes")
    }
    func record(_ plan: StudioRoute, distance: Double, seconds: Double) {
        history.insert(StudioRun(plan: plan, distance: distance, seconds: seconds), at: 0)
        history = Array(history.prefix(100))
        write(history, key: "studio.history")
        event("Ruta finalizada: " + plan.name)
    }
    func removeRun(_ id: UUID) {
        history.removeAll { $0.id == id }
        write(history, key: "studio.history")
    }
    func clearHistory() { history = []; write(history, key: "studio.history") }
    func event(_ text: String) {
        events.insert(StudioEvent(text: text), at: 0)
        events = Array(events.prefix(200))
        write(events, key: "studio.events")
    }
    func clearEvents() { events = []; write(events, key: "studio.events") }
    func request(_ plan: StudioRoute, arrival: Date? = nil, departure: Date? = nil, arm: Bool = false) {
        guard plan.valid else { return }
        pending = StudioRequest(plan: plan, arrival: arrival, departure: departure, arm: arm)
    }

    func match(_ text: String) -> StudioRoute? {
        let n = Self.normalize(text)
        let candidates = routes.filter { n.contains(Self.normalize($0.name)) }
            .sorted { $0.name.count > $1.name.count }
        return candidates.first
    }
    static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}
