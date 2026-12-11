import SwiftUI

@main
struct WaypointApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onOpenURL { url in
                    if url.scheme == "waypoint-pairing-c7f2e8b4", url.host == "route", url.path == "/review", url.query == nil {
                        RouteStudioStore.shared.openPlanner = true
                    } else { model.handleIncomingURL(url) }
                }
                .task { model.refreshLocalState() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        model.applicationBecameActive()
                    } else {
                        model.applicationBecameInactive()
                    }
                }
        }
    }
}
