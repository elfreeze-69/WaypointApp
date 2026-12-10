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
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    @State private var origin: SelectedCoordinate
    @State private var destination: SelectedCoordinate
    @State private var endpoint: Endpoint = .destination
    @State private var mode: TravelMode = .walking
    @State private var camera: MapCameraPosition
    @State private var route: MKRoute?
    @State private var stops: [SelectedCoordinate] = []
    @State private var routeLines: [MKPolyline] = []
    @State private var routeDistance: Double = 0
    @State private var points: [MKMapPoint] = []
    @State private var cumulative: [Double] = []
    @State private var distance: Double = 0
    @State private var marker: CLLocationCoordinate2D?
    @State private var speed: Double = 5
    @AppStorage("route.carMinimum") private var carMinimum = 30.0
    @AppStorage("route.carMaximum") private var carMaximum = 50.0
    @State private var elapsed: Double = 0
    @State private var isPlaying = false
    @State private var isLoading = false
    @State private var error: String?
    @State private var lookupTask: Task<Void, Never>?
    @State private var playbackTask: Task<Void, Never>?
    @State private var requestID = UUID()
    @State private var departure = Date().addingTimeInterval(60)
    @State private var isScheduled = false
    @State private var isSaving = false
    @State private var autoPlayAfterCalculation = false
    @State private var restoringMode = false
    @State private var dueEntryID: UUID?
    @State private var scheduledID: UUID?
    @Environment(\.scenePhase) private var scenePhase
    init(origin: SelectedCoordinate, destination: SelectedCoordinate) {
        _origin = State(initialValue: origin)
        _destination = State(initialValue: destination)
        _camera = State(initialValue: .region(MKCoordinateRegion(
            center: origin.coreLocationCoordinate,
            latitudinalMeters: 3000, longitudinalMeters: 3000
        )))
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
                    .onTapGesture { point in
                        guard !isPlaying, let coordinate = proxy.convert(point, from: .local),
                              CLLocationCoordinate2DIsValid(coordinate) else { return }
                        resetRoute()
                        if endpoint == .origin {
                            origin = SelectedCoordinate(coordinate)
                        } else if endpoint == .destination {
                            destination = SelectedCoordinate(coordinate)
                        } else if stops.count < 8 {
                            stops.append(SelectedCoordinate(coordinate))
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22))
                VStack(spacing: 12) {
                    Picker("Punto", selection: $endpoint) {
                        ForEach(Endpoint.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    StopSummaryView(count: stops.count, onRemove: { if !stops.isEmpty { resetRoute(); stops.removeLast() } }).disabled(isPlaying)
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
                    if mode == .driving { DrivingSpeedControls(minimum: $carMinimum, maximum: $carMaximum) }
                    if route != nil {
                        HStack {
                            Label(String(format: "%.2f km", routeDistance / 1000), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            Spacer()
                            Text(String(format: "%.1f km/h", speed))
                                .monospacedDigit()
                        }
                        .font(.subheadline)
                        ProgressView(value: distance, total: max(cumulative.last ?? 0, 1))
                        HStack {
                            Button(isPlaying ? "Pausar" : "Iniciar ruta") {
                                if isPlaying { pause() } else { play() }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Reiniciar") { cancelSchedule(); resetPlayback() }
                                .buttonStyle(.bordered).disabled(isPlaying)
                        }
                    }
                    if route != nil || isScheduled {
                        DatePicker("Hora de salida", selection: $departure, in: Date()..., displayedComponents: [.date, .hourAndMinute])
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
                    Button {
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
                    Text("Modo de desarrollador: la ruta modifica la ubicación simulada del dispositivo. Al terminar mantiene el destino; usa Stop para restaurar el GPS real.")
                        .font(.caption2).foregroundStyle(.secondary)
                    if isPlaying {
                        Text(model.backgroundKeepAliveEnabled ? "Puedes cambiar de aplicación. No fuerces el cierre de Waypoint; iOS puede suspender la ruta." : "Activa Background Keepalive para continuar al cambiar de aplicación.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
            }
            .padding()
            .navigationTitle("Rutas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                    .disabled(isPlaying)
                }
            }
            .interactiveDismissDisabled(isPlaying)
            .task { restoreSchedule() }
            .task {
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    if scenePhase == .active, isScheduled, !isPlaying { restoreSchedule() }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, !isPlaying { restoreSchedule() }
            }
            .onDisappear { pause(); lookupTask?.cancel() }
        }
    }
    private func calculate() {
        let shouldPlay = autoPlayAfterCalculation
        resetRoute()
        autoPlayAfterCalculation = shouldPlay
        let input = MKDirections.Request()
        switch mode {
        case .walking: input.transportType = .walking
        case .driving: input.transportType = .automobile
        case .cycling:
            if #available(iOS 26.0, *) {
                input.transportType = .cycling
            } else {
                error = "Las rutas en bicicleta requieren una versión de iOS compatible."
                return
            }
        }
        let waypoints = [origin] + stops + [destination]
        let id = UUID()
        requestID = id
        isLoading = true
        lookupTask = Task { @MainActor in
            defer { if requestID == id { isLoading = false } }
            do {
                let result = try await MultiStopDirections.calculate(waypoints: waypoints, transport: input.transportType)
                guard !Task.isCancelled, requestID == id else { return }
                guard let first = result.routes.first, result.points.count > 1 else { return }
                points = result.points
                routeLines = result.routes.map(\.polyline)
                routeDistance = result.routes.reduce(0) { $0 + $1.distance }
                cumulative = [0]
                for i in 1..<points.count {
                    cumulative.append(cumulative[i-1] + points[i-1].distance(to: points[i]))
                }
                guard (cumulative.last ?? 0) > 0 else {
                    error = "La ruta no tiene longitud suficiente."
                    return
                }
                route = first
                resetPlayback()
                camera = .rect(result.bounds.insetBy(dx: -result.bounds.width * 0.18 - 100, dy: -result.bounds.height * 0.18 - 100))
                if autoPlayAfterCalculation {
                    autoPlayAfterCalculation = false
                    play()
                }
            } catch {
                guard !Task.isCancelled, requestID == id else { return }
                self.error = "No se pudo calcular la ruta: " + error.localizedDescription
            }
        }
    }
    private func cancelSchedule() {
        if let scheduledID { RouteReminderStore.cancel(scheduledID) }
        scheduledID = nil
        isScheduled = false
    }
    private func schedulePreview() {
        guard route != nil, !isSaving else { return }
        let entry = ScheduledRoute(id: UUID(), origin: origin, destination: destination, mode: mode.rawValue, departure: departure, carMinimum: carMinimum, carMaximum: carMaximum, stops: stops)
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                try await RouteReminderStore.schedule(entry)
                scheduledID = entry.id
                isScheduled = true
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
    private func restoreSchedule() {
        guard let entry = RouteReminderStore.current,
              let travelMode = TravelMode(rawValue: entry.mode) else { return }
        if dueEntryID == entry.id && isLoading { return }
        if scheduledID == entry.id, entry.departure > Date() { return }
        origin = entry.origin
        destination = entry.destination
        stops = entry.stops ?? []
        if mode != travelMode { restoringMode = true; mode = travelMode }
        if let low = entry.carMinimum, let high = entry.carMaximum {
            carMinimum = min(130, max(5, low)); carMaximum = min(130, max(carMinimum, high))
        }
        departure = max(entry.departure, Date())
        if entry.departure <= Date() {
            dueEntryID = entry.id
            scheduledID = nil
            isScheduled = false
            autoPlayAfterCalculation = true
            calculate()
        } else {
            scheduledID = entry.id
            isScheduled = true
        }
    }
    private func pause() {
        playbackTask?.cancel()
    }
    private func resetPlayback() {
        pause()
        distance = 0
        elapsed = 0
        speed = mode == .driving ? (carMinimum + carMaximum) / 2 : mode.speed
        marker = points.first?.coordinate
    }
    private func resetRoute() {
        pause()
        requestID = UUID()
        lookupTask?.cancel()

        isLoading = false
        error = nil
        route = nil
        routeLines = []
        routeDistance = 0
        points = []
        cumulative = []
        resetPlayback()
    }
    private func play() {
        guard !isPlaying, scenePhase == .active,
              let total = cumulative.last, total > 0 else { return }
        if distance >= total { resetPlayback() }
        guard let start = coordinate(at: distance) else { return }
        let id = UUID()
        isPlaying = true
        error = nil
        playbackTask = Task { @MainActor in
            var completed = false
            defer {
                model.endRoutePlayback(id: id, completed: completed)
                let didFinish = completed
                Task { await RouteLiveActivity.shared.finish(completed: didFinish) }
                isPlaying = false
                playbackTask = nil
            }
            guard await model.beginRoutePlayback(id: id, at: SelectedCoordinate(start)) else {
                if !Task.isCancelled {
                    error = "No se pudo iniciar. Activa una sesión de Waypoint y comprueba la conexión."
                }
                return
            }
            await RouteLiveActivity.shared.start(mode: mode.rawValue, total: total)
            if let dueEntryID { RouteReminderStore.cancel(dueEntryID) }
            dueEntryID = nil
            let clock = ContinuousClock()
            var previous = clock.now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard !Task.isCancelled else { return }
                let now = clock.now
                let delta = previous.duration(to: now).components
                previous = now
                let dt = min(2, max(0, Double(delta.seconds) + Double(delta.attoseconds) / 1e18))
                elapsed += dt
                let variation = sin(elapsed / 6) * 0.15 + sin(elapsed / 2.7) * 0.05
                speed = mode == .driving ? (carMinimum + carMaximum) / 2 + (carMaximum - carMinimum) / 2 * min(1, max(-1, variation * 5)) : mode.speed * (1 + variation)
                let next = min(total, distance + speed / 3.6 * dt)
                guard let point = coordinate(at: next) else { return }
                let target = next >= total ? destination : SelectedCoordinate(point)
                guard await model.writeRoutePoint(target, id: id) else {
                    if !Task.isCancelled { error = "Ruta interrumpida. Verifica la conexión antes de continuar." }
                    return
                }
                distance = next
                marker = target.coreLocationCoordinate
                await RouteLiveActivity.shared.update(distance: distance, total: total, speed: speed)
                if distance >= total { completed = true; return }
            }
        }
    }
    private func coordinate(at meters: Double) -> CLLocationCoordinate2D? {
        guard points.count > 1, cumulative.count == points.count else { return nil }
        if meters <= 0 { return points.first?.coordinate }
        if meters >= (cumulative.last ?? 0) { return points.last?.coordinate }
        var low = 1
        var high = cumulative.count - 1
        while low < high {
            let mid = (low + high) / 2
            if cumulative[mid] < meters { low = mid + 1 } else { high = mid }
        }
        let i = low
        let span = cumulative[i] - cumulative[i-1]
        let t = span > 0 ? (meters - cumulative[i-1]) / span : 0
        let a = points[i-1], b = points[i]
        return MKMapPoint(x: a.x + (b.x-a.x)*t, y: a.y + (b.y-a.y)*t).coordinate
    }
}
