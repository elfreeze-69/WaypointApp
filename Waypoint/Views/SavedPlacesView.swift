import SwiftUI

struct SavedPlacesView: View {
    @ObservedObject var store: SavedPlacesStore
    let coordinate: SelectedCoordinate
    let onSelect: (SelectedCoordinate) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var folder = ""
    @State private var search = ""
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            List {
                Section("Guardar ubicación seleccionada") {
                    TextField("Nombre (Casa, trabajo…)", text: $name)
                    TextField("Carpeta (opcional)", text: $folder)
                    Button {
                        store.addFavorite(name: name, coordinate: coordinate, folder: folder.isEmpty ? nil : folder)
                        name = ""
                    } label: {
                        Label("Añadir a favoritos", systemImage: "star")
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section("Favoritos") {
                    if store.favorites.isEmpty {
                        Text("Todavía no tienes favoritos.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(Set(store.favorites.map { $0.folder ?? "Sin carpeta" })).sorted(), id: \.self) { group in
                        DisclosureGroup(group) {
                            ForEach(store.favorites.filter { ($0.folder ?? "Sin carpeta") == group && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }) { place in
                                placeRow(place, symbol: "star.fill").swipeActions { Button("Eliminar", role: .destructive) { store.removeFavorite(place.id) } }
                            }
                        }
                    }
                }
                Section("Historial") {
                    if store.history.isEmpty {
                        Text("No hay ubicaciones recientes.").foregroundStyle(.secondary)
                    }
                    ForEach(store.history) { place in
                        placeRow(place, symbol: "clock")
                    }
                    if !store.history.isEmpty {
                        Button("Borrar historial", role: .destructive) { confirmClear = true }
                    }
                }
            }
            .navigationTitle("Lugares")
            .searchable(text: $search)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
            .confirmationDialog("¿Borrar todo el historial?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Borrar", role: .destructive) { store.clearHistory() }
            }
        }
    }

    private func placeRow(_ place: SavedPlace, symbol: String) -> some View {
        Button {
            onSelect(place.coordinate)
            dismiss()
        } label: {
            Label {
                VStack(alignment: .leading) {
                    Text(place.name).foregroundStyle(.primary)
                    Text(place.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: symbol)
            }
        }
    }
}
