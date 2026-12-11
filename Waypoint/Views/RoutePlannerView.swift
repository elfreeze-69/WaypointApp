import MapKit
import SwiftUI
/// Developer location route playback with a stationary destination.
@MainActor
struct RoutePlannerView: View {
    enum TravelMode: String, CaseIterable, Identifiable {
        case walking = "A pie"
        case cycling = "Bicicleta"
        case driving = "Coche"
        var id: String { rawValue }
        var speed: Double {
            switch self {
            case .walking: return 5
            case .cycling: return 18
            case .driving: return 40
            }
        }
        var symbol: String {
            switch self {
            case .walking: return "figure.walk"
            case .cycling: return "bicycle"
            case .driving: return "car.fill"
            }
        }
    }
    enum Endpoint: String, CaseIterable, Identifiable {
        case origin = "Origen"
        case destination = "Destino"
        case stop = "Parada"
        var id: String { rawValue }
    }
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var model: AppModel
    @State var origin: SelectedCoordinate
    @State var destination: SelectedCoordinate
    @State var endpoint: Endpoint = .destination
    @State var mode: TravelMode = .walking
    @State var camera: MapCameraPosition
    @State var route: MKRoute?
    @State var stops: [SelectedCoordinate] = []
    @State var routeLines: [MKPolyline] = []
    @State var routeDistance: Double = 0
    @State var points: [MKMapPoint] = []
    @State var cumulative: [Double] = []
    @State var distance: Double = 0
    @State var marker: CLLocationCoordinate2D?
    @State var speed: Double = 5
    @AppStorage("route.automaticSpeed") var automaticSpeed = true
    @AppStorage("route.arrivalAlert") var arrivalAlert = true
    @State var bands: [RouteSpeedBand] = []
    @State var lastVerified: Date?
    @State var showPlacePicker = false
    @State var changingDestination = false
    @State var pendingDestination: SelectedCoordinate?
    @State var showDetails = true
    @State var targetArrival = Date().addingTimeInterval(3600)
    @State var useTargetArrival = false
    @State var checkpointAvailable = RouteCheckpoint.current != nil
    @State var lastCheckpoint: Double = -10
    @AppStorage("route.carMinimum") var carMinimum = 30.0
    @AppStorage("route.carMaximum") var carMaximum = 50.0
    @State var elapsed: Double = 0
    @State var isPlaying = false
    @State var isLoading = false
    @State var error: String?
    @State var lookupTask: Task<Void, Never>?
    @State var playbackTask: Task<Void, Never>?
    @State var requestID = UUID()
    @State var departure = Date().addingTimeInterval(60)
    @State var holdOriginUntilDeparture = false
    @State var waitingUntil: Date?
    @State var isScheduled = false
    @State var isSaving = false
    @State var autoPlayAfterCalculation = false
    @State var restoringMode = false
    @State var dueEntryID: UUID?
    @State var scheduledID: UUID?
    @Environment(\.scenePhase) var scenePhase
    @State var studioRequest: StudioRequest?
    @State var studioName = "Mi ruta"
    @State var studioID = UUID()
    @State var studioSymbol = "map.fill"
    @State var studioColor = "Azul"
    @State var stopWaits: [Int] = []
    @State var stopMarkers: [StudioStopMarker] = []
    @State var finishedStops: Set<Int> = []
    @State var finishAction: RouteFinishAction = .keep
    @State var returnWait = 0
    @State var alternativeIndex = 0
    @State var alternativeCount = 1
    @State var displayMode = 0
    @State var showStudioOptions = false
    @State var showRouteLibrary = false
    @State var showStopEditor = false
    @State var stopWaiting = false
    @State var returnPending = false
    @State var studioStartDate: Date?
    @AppStorage("route.smartRecovery") var smartRecovery = true
    @State var recoveryOffered = false
    init(origin: SelectedCoordinate, destination: SelectedCoordinate, request: StudioRequest? = nil) {
        _studioRequest = State(initialValue: request)
        _origin = State(initialValue: origin)
        _destination = State(initialValue: destination)
        _camera = State(initialValue: .region(MKCoordinateRegion(
            center: origin.coreLocationCoordinate,
            latitudinalMeters: 3000, longitudinalMeters: 3000
        )))
    }
    var hasRoute: Bool { points.count > 1 && (cumulative.last ?? 0) > 0 }
    var remainingSeconds: Double {
        let travel = RoutePlanningTools.remainingSeconds(distance: distance, total: cumulative.last ?? 0,
            bands: mode == .driving && automaticSpeed ? bands : [],
            fallback: mode == .driving ? (carMinimum + carMaximum) / 2 : mode.speed)
        return travel + remainingStopSeconds
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                MapReader { proxy in
                    Map(position: $camera) {
                        Marker("Origen", coordinate: origin.coreLocationCoordinate).tint(.green)
                        Marker("Destino", coordinate: destination.coreLocationCoordinate).tint(.red)
                        ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                            Marker("Parada \(index + 1)", coordinate: stop.coreLocationCoordinate).tint(.orange)
                        }
                        ForEach(routeLines.indices, id: \.self) { index in
                            MapPolyline(routeLines[index]).stroke(.blue, lineWidth: 5)
                        }
                        if let marker {
                            Annotation("Ubicación de ruta", coordinate: marker) {
                                Image(systemName: mode.symbol)
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .padding(9)
                                    .background(.blue, in: Circle())
                            }
                        }
                    }
                    .mapStyle(.standard(elevation: .realistic))
                    .mapControls { MapCompass(); MapPitchToggle() }
                    .onTapGesture { point in
                        guard !isPlaying, let coordinate = proxy.convert(point, from: .local),
                              CLLocationCoordinate2DIsValid(coordinate) else { return }
                        resetRoute()
                        if endpoint == .origin {
                            origin = SelectedCoordinate(coordinate)
                        } else if endpoint == .destination {
                            destination = SelectedCoordinate(coordinate)
                        } else if stops.count < 8 {
                            stops.append(SelectedCoordinate(coordinate)); stopWaits.append(0)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .frame(minHeight: 170)
                if displayMode == 0 { plannerPanel } else { studioCompactPanel }
            }
            .padding()
            .navigationTitle("Rutas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }.disabled(isPlaying)
                }
                ToolbarItem(placement: .primaryAction) { studioViewMenu }
            }
            .interactiveDismissDisabled(isPlaying)
            .sheet(isPresented: $showPlacePicker) {
                RoutePlacePicker(center: marker.map { SelectedCoordinate($0) } ?? origin) { selection in
                    selectPlace(selection)
                }
            }
            .sheet(isPresented: $showRouteLibrary) { StudioLibraryView { plan in loadStudioPlan(StudioRequest(plan: plan)) } }
            .sheet(isPresented: $showStopEditor) { studioStopEditor }
            .sheet(isPresented: $showStudioOptions) { studioOptions }
            .task { if let request = studioRequest { loadStudioPlan(request) } else { restoreSchedule() } }
            .task {
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    if scenePhase == .active, isScheduled, !isPlaying { restoreSchedule() }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, !isPlaying { restoreSchedule() }
                if phase != .active { saveCheckpoint() }
            }
            .onChange(of: isPlaying) { _, playing in
                if !playing, let next = pendingDestination {
                    pendingDestination = nil
                    replan(to: next, resume: true)
                } else if !playing, returnPending { startReturnLeg() }
            }
            .onAppear {
                RouteControlBridge.pause = { guard isPlaying else { return false }; pause(); return true }
                RouteControlBridge.resume = {
                    guard !isPlaying, hasRoute, distance < (cumulative.last ?? 0), model.simulatedCoordinate != nil else { return false }
                    play(allowExistingSession: true); return true
                }
            }
            .onDisappear {
                RouteControlBridge.pause = nil; RouteControlBridge.resume = nil
                pause(); lookupTask?.cancel(); saveCheckpoint()
            }
        }
    }

    private var plannerPanel: some View {
        VStack(spacing: 8) {
            Button {
                withAnimation(.easeInOut) { showDetails.toggle() }
            } label: {
                Label(showDetails ? "Ocultar configuración" : "Mostrar configuración",
                    systemImage: showDetails ? "chevron.down" : "chevron.up")
                    .font(.subheadline)
            }.buttonStyle(.plain)
            ScrollView {
                VStack(spacing: 12) {
                    if checkpointAvailable && !hasRoute && !isLoading {
                        Button("Recuperar última ruta") { restoreCheckpoint() }
                            .buttonStyle(.borderedProminent)
                    }
                    if showDetails { configurationControls; studioTools }
                    if hasRoute { playbackControls }
                    if let waitingUntil {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            VStack(alignment: .leading, spacing: 5) {
                                Label(stopWaiting ? "En parada" : "Esperando en el origen", systemImage: "hourglass")
                                    .font(.headline).foregroundStyle(.blue)
                                Text("Salida: " + waitingUntil.formatted(date: .omitted, time: .shortened))
                                Text("Tiempo restante: " + String(max(0, Int(ceil(waitingUntil.timeIntervalSince(context.date))))) + " s")
                                    .monospacedDigit()
                                Text("Velocidad: 0 km/h").font(.caption)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                    if showDetails && (hasRoute || isScheduled) {
                        DatePicker("Hora de salida", selection: $departure, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                            .disabled(isPlaying)
                            .onChange(of: departure) { _, _ in if isScheduled && !isSaving { schedulePreview() } }
                        Toggle("Mantener origen hasta la salida", isOn: $holdOriginUntilDeparture)
                            .disabled(isPlaying || distance > 0)
                        if holdOriginUntilDeparture {
                            Text("Al iniciar, la ubicación de prueba se fijará en el origen y esperará hasta la hora elegida.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button(isScheduled ? "Cancelar programación" : "Programar aviso de ruta") {
                            if isScheduled { cancelSchedule() } else { schedulePreview() }
                        }
                        .disabled(isSaving || isPlaying)
                        .buttonStyle(.bordered)
                        if isScheduled {
                            Text("Te avisaremos a la hora indicada. Abre Waypoint para iniciar la ruta si la sesión está disponible.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    }
                    if showDetails { Button {
                        calculate()
                    } label: {
                        if isLoading {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Label("Calcular ruta", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isLoading || isPlaying || (origin == destination && stops.isEmpty))
                    }
                    Text("Modo de desarrollador: prueba únicamente en dispositivos autorizados. Acción final: " + finishAction.rawValue + ".")
                        .font(.caption2).foregroundStyle(.secondary)
                    if isPlaying {
                        Text(model.backgroundKeepAliveEnabled ? "Puedes cambiar de aplicación. No fuerces el cierre de Waypoint; iOS puede suspender la ruta." : "Activa Background Keepalive para continuar al cambiar de aplicación.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(maxHeight: showDetails ? 400 : 245)
        }
        .padding(12)
        .modifier(RouteGlassPanel())
    }

    private var configurationControls: some View {
        VStack(spacing: 12) {
                    Picker("Punto", selection: $endpoint) {
                        ForEach(Endpoint.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isPlaying)
                    Button {
                        changingDestination = false
                        showPlacePicker = true
                    } label: { Label("Buscar o elegir favorito", systemImage: "magnifyingglass") }
                    .buttonStyle(.bordered).disabled(isPlaying || isLoading)
                    Button("Editar paradas (\(stops.count))") { showStopEditor = true }.disabled(isPlaying || isLoading)
                    Picker("Transporte", selection: $mode) {
                        ForEach(TravelMode.allCases) { mode in
                            Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isPlaying)
                    .onChange(of: mode) { _, _ in
                        if restoringMode { restoringMode = false } else { resetRoute() }
                    }
                    if mode == .driving {
                        Toggle("Velocidad adaptativa", isOn: $automaticSpeed)
                        if automaticSpeed {
                            Text(RoutePlanningTools.band(at: distance, bands: bands)?.label ?? "Estimación según vía")
                                .font(.caption).foregroundStyle(.secondary)
                        } else { DrivingSpeedControls(minimum: $carMinimum, maximum: $carMaximum) }
                    }
                    Toggle("Aviso de llegada", isOn: $arrivalAlert)
        }
    }

    private var playbackControls: some View {
        VStack(spacing: 12) {
                        HStack {
                            Label(String(format: "%.2f km", routeDistance / 1000), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            Spacer()
                            Text(String(format: "%.1f km/h", speed))
                                .monospacedDigit()
                        }
                        .font(.subheadline)
                        ProgressView(value: distance, total: max(cumulative.last ?? 0, 1))
                        arrivalSummary
                        connectionSummary
                        studioTimeline
                        Button("Cambiar destino (nueva ruta)") {
                            changingDestination = true
                            showPlacePicker = true
                        }.buttonStyle(.bordered).disabled(isLoading || waitingUntil != nil)
                        Button("Ver recorrido completo") { frameRoute() }
                            .buttonStyle(.bordered)
                        if showDetails {
                            Toggle("Llegada a una hora concreta", isOn: $useTargetArrival).disabled(isPlaying)
                            if useTargetArrival {
                                DatePicker("Llegar a las", selection: $targetArrival, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                                Text(targetArrival.timeIntervalSinceNow >= remainingSeconds
                                    ? "Salida recomendada: " + targetArrival.addingTimeInterval(-remainingSeconds).formatted(date: .abbreviated, time: .shortened)
                                    : "No es viable con la velocidad actual.")
                                    .font(.caption).foregroundStyle(.secondary)
                                Button("Usar hora de salida recomendada") {
                                    departure = max(Date(), targetArrival.addingTimeInterval(-remainingSeconds))
                                }.disabled(isPlaying || targetArrival.timeIntervalSinceNow <= remainingSeconds)
                            }
                        }
                        HStack {
                            Button(isPlaying ? (waitingUntil != nil ? "Cancelar espera" : "Pausar") : (distance > 0 && distance < (cumulative.last ?? 0) ? "Reanudar" : (holdOriginUntilDeparture && departure > Date() ? "Iniciar y esperar" : "Iniciar ruta"))) {
                                if isPlaying { pause() } else { play() }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Reiniciar") { cancelSchedule(); resetPlayback(); saveCheckpoint() }
                                .buttonStyle(.bordered).disabled(isPlaying)
                        }
        }
    }

    private var arrivalSummary: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Llegada estimada").font(.caption)
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    let planned = (stopWaiting ? context.date : waitingUntil) ?? (holdOriginUntilDeparture && distance == 0 ? departure : context.date)
                    Text(max(context.date, planned).addingTimeInterval(remainingSeconds), style: .time)
                        .font(.title2.weight(.semibold))
                }
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text(String(format: "%.1f km restantes", max(0, (cumulative.last ?? 0) - distance) / 1000))
                Text("\(Int(ceil(remainingSeconds / 60))) min restantes")
            }.font(.subheadline)
        }.monospacedDigit()
    }

    private var connectionSummary: some View {
        TimelineView(.periodic(from: .now, by: 2)) { context in
            let recent = lastVerified.map { context.date.timeIntervalSince($0) < 10 } ?? false
            let verified = isPlaying && recent && model.simulatedCoordinate != nil && !model.areLocationWritesPausedForCellularHandoff
            Label(verified ? "Conexión de ruta verificada" : (isPlaying ? "Conexión pendiente de verificar" : "Ruta inactiva"),
                  systemImage: verified ? "checkmark.shield.fill" : "shield")
                .font(.caption)
                .foregroundStyle(verified ? Color.green : Color.secondary)
        }
    }
}
