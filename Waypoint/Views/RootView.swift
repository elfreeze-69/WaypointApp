import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var studio = RouteStudioStore.shared
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                MapSpoofView()
            }.tabItem { Label("Mapa", systemImage: "map.fill") }.tag(0)
            NavigationStack {
                IntelligenceView()
            }.tabItem { Label("Intelligence", systemImage: "sparkles") }.tag(1)
            NavigationStack {
                SetupView(embedded: true)
            }.tabItem { Label("Ajustes", systemImage: "gearshape.fill") }.tag(2)
        }
        .onChange(of: studio.pending?.id) { _, id in if id != nil { tab = 0 } }
        .onChange(of: studio.openPlanner) { _, value in if value { tab = 0 } }
        .sheet(isPresented: $model.isSetupPresented) {
            NavigationStack { SetupView() }
        }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
    }
}
