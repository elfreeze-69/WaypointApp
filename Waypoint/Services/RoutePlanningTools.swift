import MapKit
import SwiftUI
import UserNotifications
import UIKit
import AudioToolbox

struct RouteSpeedBand: Codable {
    let end: Double
    let speed: Double
    let label: String
}

@MainActor
enum RoutePlanningTools {
    // MapKit exposes instructions and geometry, not posted limits. These are
    // conservative simulation estimates, never verified legal speed limits.
    static func speedBands(routes: [MKRoute], total: Double) -> [RouteSpeedBand] {
        let steps = routes.flatMap(\.steps).filter { $0.distance > 0 }
        let sum = steps.reduce(0.0) { $0 + $1.distance }
        guard sum > 0 else { return [RouteSpeedBand(end: total, speed: 40, label: "Vía sin clasificar")] }
        var end = 0.0
        return steps.map { step in
            end += total * step.distance / sum
            let text = step.instructions.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
            let speed: Double
            let label: String
            if text.range(of: "salida|incorpora|ramal|rampa|exit|ramp", options: .regularExpression) != nil {
                speed = 45; label = "Enlace"
            } else if text.range(of: "autovia|autopista|motorway|freeway|\\bap[- ]?\\d+\\b|\\ba[- ]?\\d{1,2}\\b", options: .regularExpression) != nil {
                speed = 110; label = "Autovía / autopista estimada"
            } else if text.range(of: "carretera|\\bn[- ]?\\d+\\b|\\bcv[- ]?\\d+\\b", options: .regularExpression) != nil {
                speed = 70; label = "Carretera estimada"
            } else {
                speed = 40; label = "Urbana / sin clasificar"
            }
            return RouteSpeedBand(end: end, speed: speed, label: label)
        }
    }

    static func band(at distance: Double, bands: [RouteSpeedBand]) -> RouteSpeedBand? {
        bands.first { $0.end > distance } ?? bands.last
    }

    static func remainingSeconds(distance: Double, total: Double, bands: [RouteSpeedBand], fallback: Double) -> Double {
        guard total > distance else { return 0 }
        var position = distance
        var seconds = 0.0
        for band in bands where band.end > position {
            let end = min(total, band.end)
            guard end > position else { continue }
            seconds += (end - position) / (max(1, band.speed) / 3.6)
            position = end
        }
        return seconds + max(0, total - position) / (max(1, fallback) / 3.6)
    }

    static func requestArrivalPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    static func notifyArrival() async {
        if UIApplication.shared.applicationState == .active {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            AudioServicesPlaySystemSound(1007)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Ruta finalizada"
        content.body = "Has llegado al destino de tu ruta de prueba."
        content.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "waypoint.arrival." + UUID().uuidString, content: content, trigger: nil))
    }
}

struct RouteCheckpoint: Codable {
    let origin: SelectedCoordinate
    let destination: SelectedCoordinate
    let stops: [SelectedCoordinate]
    let mode: String
    let coordinates: [SelectedCoordinate]
    let bands: [RouteSpeedBand]
    let distance: Double
    let elapsed: Double
    let carMinimum: Double
    let carMaximum: Double
    let automatic: Bool
    var holdDeparture: Date? = nil
    var studio: StudioRoute? = nil
    var stopMarkers: [StudioStopMarker]? = nil
    var finishedStops: [Int]? = nil
    private static let key = "waypoint.route.checkpoint.v1"

    static var current: Self? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

@MainActor
struct RoutePlacePicker: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var search = PlaceSearchController()
    @StateObject private var places = SavedPlacesStore()
    @State private var query = ""
    @State private var importLink = ""
    @State private var error: String?
    @State private var busy = false
    let center: SelectedCoordinate
    let onSelect: (SelectedCoordinate) -> Void

    private var region: MKCoordinateRegion {
        MKCoordinateRegion(center: center.coreLocationCoordinate, latitudinalMeters: 100_000, longitudinalMeters: 100_000)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Buscar dirección o lugar") {
                    TextField("Calle, ciudad o establecimiento", text: $query)
                        .onChange(of: query) { _, value in search.update(query: value, region: region) }
                        .onSubmit { resolve(query) }
                    ForEach(search.suggestions) { item in
                        Button {
                            Task {
                                busy = true
                                defer { busy = false }
                                do { choose(try await search.resolve(item, region: region).placemark.coordinate) }
                                catch { self.error = error.localizedDescription }
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.title)
                                Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }.disabled(busy)
                    }
                    Button("Buscar") { resolve(query) }.disabled(query.isEmpty || busy)
                }
                Section("Favoritos") {
                    if places.favorites.isEmpty { Text("No hay favoritos guardados").foregroundStyle(.secondary) }
                    ForEach(places.favorites) { place in
                        Button { choose(place.coordinate.coreLocationCoordinate) } label: {
                            Label(place.name, systemImage: "star")
                        }.disabled(busy)
                    }
                }
                Section("Importar desde Apple Maps") {
                    TextField("Pega un enlace de Mapas", text: $importLink)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Importar ubicación") { importMapsLink() }.disabled(importLink.isEmpty || busy)
                    Text("En Mapas, comparte el lugar y copia el enlace. No se importa una ruta completa.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if busy { ProgressView() }
                if let error { Text(error).foregroundStyle(.orange) }
            }
            .navigationTitle("Seleccionar lugar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
        }
        .onDisappear { search.cancelAll() }
    }

    private func choose(_ coordinate: CLLocationCoordinate2D) {
        guard CLLocationCoordinate2DIsValid(coordinate) else { error = "Coordenadas no válidas."; return }
        onSelect(SelectedCoordinate(coordinate))
        dismiss()
    }

    private func resolve(_ value: String) {
        guard !busy, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task {
            busy = true
            defer { busy = false }
            do { choose(try await search.resolve(query: value, region: region).placemark.coordinate) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func importMapsLink() {
        guard let url = URLComponents(string: importLink.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https" || url.scheme == "maps",
              url.scheme == "maps" || url.host == "maps.apple.com" else {
            error = "Pega un enlace de maps.apple.com válido."; return
        }
        let items = url.queryItems ?? []
        for name in ["coordinate", "ll", "sll", "center"] {
            if let value = items.first(where: { $0.name == name })?.value {
                let numbers = value.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                if numbers.count == 2 {
                    choose(CLLocationCoordinate2D(latitude: numbers[0], longitude: numbers[1])); return
                }
            }
        }
        for name in ["destination", "daddr", "address", "q", "query", "name"] {
            if let value = items.first(where: { $0.name == name })?.value, !value.isEmpty {
                resolve(value); return
            }
        }
        error = "Este enlace no incluye una dirección o coordenadas reconocibles. Copia el nombre o la dirección y búscalo arriba."
    }
}

struct RouteGlassPanel: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 28))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
        }
    }
}
