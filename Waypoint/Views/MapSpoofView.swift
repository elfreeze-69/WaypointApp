import MapKit
import SwiftUI

@MainActor
struct MapSpoofView: View {
    @EnvironmentObject var model: AppModel

    @ObservedObject var pathMonitor = CellularPathMonitor.shared
    @StateObject var placeSearch = PlaceSearchController()
    @State var selection: SelectedCoordinate
    @State var cameraPosition: MapCameraPosition
    @State var visibleRegion: MKCoordinateRegion
    @State var searchText = ""
    @State var isSearching = false
    @State var isSearchPresented = false
    @State var searchTask: Task<Void, Never>?
    @State var searchOperationID: UUID?
    @State var displayedEvent: SimulationEvent?
    @State var eventDismissTask: Task<Void, Never>?
    @State var isCellularHandoffConfirmationPresented = false
    @State var isKeepaliveResumeConfirmationPresented = false
    @State var isRoutePlannerPresented = false
    @State var isIntelligencePresented = false
    @State var mapFullScreen = false
    @State var studioRequest: StudioRequest?
    @ObservedObject var studio = RouteStudioStore.shared
    @State var isSavedPlacesPresented = false
    @StateObject var savedPlaces = SavedPlacesStore()
    @Environment(\.scenePhase) private var scenePhase

    private static let storedCoordinateKey = "selectedCoordinate"
    private static let defaultCoordinate = SelectedCoordinate(latitude: 48.8566, longitude: 2.3522)

    init() {
        let initial = Self.loadStoredCoordinate() ?? Self.defaultCoordinate
        let region = MKCoordinateRegion(
            center: initial.coreLocationCoordinate,
            latitudinalMeters: 6_000,
            longitudinalMeters: 6_000
        )

        _selection = State(initialValue: initial)
        _cameraPosition = State(initialValue: .region(region))
        _visibleRegion = State(initialValue: region)
    }

    var body: some View {
        searchAwareContent
            .onChange(of: selection) { _, coordinate in
                Self.store(coordinate)
            }
            .onChange(of: model.simulationEvent) { _, event in
                show(event)
                if let event, let coordinate = event.coordinate,
                   event.kind == .started || event.kind == .moved {
                    savedPlaces.record(coordinate)
                }
            }
            .onChange(of: model.isCellularHandoffInProgress) { _, isInProgress in
                guard isInProgress else { return }
                searchTask?.cancel()
                searchOperationID = nil
                isSearching = false
                isSearchPresented = false
                placeSearch.cancelAll()
                placeSearch.clearSuggestions()
            }
            .onChange(of: model.isCellularLaunchRunning) { _, isRunning in
                guard isRunning else { return }
                searchTask?.cancel()
                searchOperationID = nil
                isSearching = false
                isSearchPresented = false
                placeSearch.cancelAll()
                placeSearch.clearSuggestions()
            }
            .task { openStudioRequest(); openDueRoutePreview() }
            .onAppear { openStudioRequest(); openStudioPlace() }
            .onChange(of: studio.selectedPlace) { _, _ in openStudioPlace() }
            .onChange(of: studio.pending?.id) { _, _ in openStudioRequest() }
            .onChange(of: studio.openPlanner) { _, _ in openStudioRequest() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { openDueRoutePreview() }
            }
            .onDisappear {
                searchTask?.cancel()
                eventDismissTask?.cancel()
                placeSearch.cancelAll()
            }
    }

    func openStudioPlace() {
        guard let place = studio.selectedPlace, place.isValid else { return }
        studio.selectedPlace = nil
        selection = place
        cameraPosition = .region(MKCoordinateRegion(center: place.coreLocationCoordinate, latitudinalMeters: 2000, longitudinalMeters: 2000))
    }

    func openStudioRequest() {
        guard !isRoutePlannerPresented, !model.isCellularLaunchRunning, !model.isCellularHandoffInProgress else { return }
        if isIntelligencePresented, studio.pending != nil { isIntelligencePresented = false; return }
        if let request = studio.pending {
            studioRequest = request
            studio.pending = nil
            isIntelligencePresented = false
            isRoutePlannerPresented = true
        } else if studio.openPlanner {
            studio.openPlanner = false
            isRoutePlannerPresented = true
        }
    }

    func openDueRoutePreview() {
        guard let route = RouteReminderStore.current, route.departure <= Date(),
              !model.isSetupPresented, !model.isCellularStartPresented,
              !model.isCellularHandoffInProgress, !isSavedPlacesPresented else { return }
        isRoutePlannerPresented = true
    }

    private static func loadStoredCoordinate() -> SelectedCoordinate? {
        guard let data = UserDefaults.standard.data(forKey: storedCoordinateKey),
              let coordinate = try? JSONDecoder().decode(SelectedCoordinate.self, from: data),
              coordinate.isValid else {
            return nil
        }
        return coordinate
    }

    private static func store(_ coordinate: SelectedCoordinate) {
        guard let data = try? JSONEncoder().encode(coordinate) else { return }
        UserDefaults.standard.set(data, forKey: storedCoordinateKey)
    }
}
