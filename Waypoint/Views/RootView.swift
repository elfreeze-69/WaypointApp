import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var studio = RouteStudioStore.shared
    @State private var tab = 0
    @State private var showSearch = false

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                MapSpoofView()
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }.accessibilityLabel("Buscador universal") } }
            }.tabItem { Label("Mapa", systemImage: "map.fill") }.tag(0)
            NavigationStack {
                IntelligenceView()
            }.tabItem { Label("Intelligence", systemImage: "sparkles") }.tag(1)
            NavigationStack {
                SetupView(embedded: true)
            }.tabItem { Label("Ajustes", systemImage: "gearshape.fill") }.tag(2)
        }
        .onChange(of: studio.selectedPlace) { _, coordinate in if coordinate != nil { tab = 0 } }
        .onChange(of: studio.pending?.id) { _, id in if id != nil { tab = 0 } }
        .onChange(of: studio.openPlanner) { _, value in if value { tab = 0 } }
        .sheet(isPresented: $showSearch) {
            StudioSearchView { destination in
                showSearch = false
                if destination == "Intelligence" { tab = 1 }
                else if destination == "Ajustes" { tab = 2 }
                else { tab = 0; studio.openPlanner = true }
            }
        }
        .sheet(isPresented: $model.isSetupPresented) {
            NavigationStack { SetupView() }
        }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
    }
}
