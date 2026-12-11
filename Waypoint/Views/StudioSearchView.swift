import SwiftUI
import MapKit

@MainActor
struct StudioSearchView: View {
    @ObservedObject private var studio = RouteStudioStore.shared
    @StateObject private var places = SavedPlacesStore()
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false
    @State private var lookupError: String?
    var onNavigate: (String) -> Void

    private func matches(_ name: String) -> Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        name.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Rutas guardadas") {
                    ForEach(studio.routes.filter { matches($0.name) }) { route in
                        Button { studio.request(route); dismiss() } label: {
                            Label(route.name, systemImage: route.symbol)
                        }
                    }
                }
                Section("Favoritos") {
                    ForEach(places.favorites.filter { matches($0.name) }) { place in
                        Button { studio.selectedPlace = place.coordinate; dismiss() } label: {
                            Label(place.name, systemImage: "star.fill")
                        }
                    }
                }
                Section("Aplicación") {
                    ForEach(["Intelligence", "Ajustes", "Planificador de rutas"].filter { matches($0) }, id: \.self) { item in
                        Button(item) { onNavigate(item) }
                    }
                }
                Section("Buscar ubicaciones") {
                    Button("Buscar en Mapas") { Task { await lookup() } }
                        .disabled(searching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if searching { ProgressView() }
                    if let lookupError { Text(lookupError).foregroundStyle(.secondary) }
                    ForEach(Array(results.enumerated()), id: \.offset) { _, item in
                        Button {
                            studio.selectedPlace = SelectedCoordinate(item.placemark.coordinate)
                            dismiss()
                        } label: {
                            Label(item.name ?? "Ubicación", systemImage: "mappin")
                        }
                    }
                }
            }
            .navigationTitle("Buscar en Waypoint")
            .searchable(text: $query, prompt: "Rutas, lugares y ajustes")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { dismiss() } } }
        }
    }

    private func lookup() async {
        searching = true
        lookupError = nil
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        do {
            results = try await MKLocalSearch(request: request).start().mapItems
            if results.isEmpty { lookupError = "No se encontraron ubicaciones." }
        } catch { results = []; lookupError = "No se pudo completar la búsqueda." }
    }
}
