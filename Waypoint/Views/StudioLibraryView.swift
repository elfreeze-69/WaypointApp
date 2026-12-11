import SwiftUI

struct StudioLibraryView: View {
    @ObservedObject private var store = RouteStudioStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var confirmClear = false
    var onSelect: ((StudioRoute) -> Void)? = nil

    var body: some View {
        NavigationStack {
            List {
                Section("Rutas guardadas") {
                    if store.routes.isEmpty { Text("Guarda tu primera ruta desde el planificador.").foregroundStyle(.secondary) }
                    ForEach(store.routes.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { route in
                        Button { select(route) } label: {
                            HStack {
                                Image(systemName: route.symbol).foregroundStyle(tint(route.color))
                                VStack(alignment: .leading) {
                                    Text(route.name).font(.headline)
                                    Text(route.mode + " · " + String(route.stops.count) + " paradas").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }.swipeActions { Button("Eliminar", role: .destructive) { store.remove(route.id) } }
                    }
                }
                Section("Historial") {
                    if store.history.isEmpty { Text("Aquí aparecerán los recorridos completados.").foregroundStyle(.secondary) }
                    ForEach(store.history.filter { search.isEmpty || $0.plan.name.localizedCaseInsensitiveContains(search) }) { run in
                        Button { select(run.plan) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(run.plan.name).font(.headline)
                                Text(run.date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                                Text(String(format: "%.2f km · %.0f min · %@", run.distance / 1000, run.seconds / 60, run.plan.mode)).font(.caption)
                            }
                        }.swipeActions { Button("Eliminar", role: .destructive) { store.removeRun(run.id) } }
                    }
                    if !store.history.isEmpty { Button("Borrar historial", role: .destructive) { confirmClear = true } }
                }
            }.navigationTitle("Biblioteca")
                .searchable(text: $search)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { dismiss() } } }
                .confirmationDialog("¿Borrar todo el historial?", isPresented: $confirmClear) {
                    Button("Borrar", role: .destructive) { store.clearHistory() }
                }
        }
    }
    private func select(_ route: StudioRoute) {
        if let onSelect { onSelect(route) }
        else { store.request(route) }
        dismiss()
    }
    private func tint(_ color: String) -> Color {
        switch color { case "Morado": return .purple; case "Verde": return .green; case "Naranja": return .orange; default: return .blue }
    }
}

struct StudioActivityView: View {
    @ObservedObject private var store = RouteStudioStore.shared
    @State private var confirm = false
    var body: some View {
        List {
            if store.events.isEmpty { Text("No hay actividad registrada.").foregroundStyle(.secondary) }
            ForEach(store.events) { event in
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.text)
                    Text(event.date.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.navigationTitle("Centro de actividad")
            .toolbar { Button("Borrar") { confirm = true }.disabled(store.events.isEmpty) }
            .confirmationDialog("¿Borrar los eventos?", isPresented: $confirm) {
                Button("Borrar", role: .destructive) { store.clearEvents() }
            }
    }
}
