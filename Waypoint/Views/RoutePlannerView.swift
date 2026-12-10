import MapKit
import SwiftUI

/// A route preview that never writes to the device's simulated GPS.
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
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var origin: SelectedCoordinate
    @State private var destination: SelectedCoordinate
    @State private var endpoint: Endpoint = .destination
    @State private var mode: TravelMode = .walking
    @State private var camera: MapCameraPosition
    @State private var route: MKRoute?
    @State private var points: [MKMapPoint] = []
    @State private var cumulative: [Double] = []
    @State private var distance: Double = 0
    @State private var marker: CLLocationCoordinate2D?
    @State private var speed: Double = 5
    @State private var elapsed: Double = 0
    @State private var isPlaying = false
    @State private var isLoading = false
    @State private var error: String?
    @State private var request: MKDirections?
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
                        if let route {
                            MapPolyline(route.polyline).stroke(.blue, lineWidth: 5)
                        }
                        if let marker {
                            Annotation("Vista previa", coordinate: marker) {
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
                        guard let coordinate = proxy.convert(point, from: .local),
                              CLLocationCoordinate2DIsValid(coordinate) else { return }
                        resetRoute()
                        if endpoint == .origin {
                            origin = SelectedCoordinate(coordinate)
                        } else {
                            destination = SelectedCoordinate(coordinate)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22))
                VStack(spacing: 12) {
                    Picker("Punto", selection: $endpoint) {
                        ForEach(Endpoint.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text("Selecciona el origen o destino y toca el mapa.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("Transporte", selection: $mode) {
                        ForEach(TravelMode.allCases) { mode in
                            Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: mode) { _, _ in
                        if restoringMode { restoringMode = false } else { resetRoute() }
                    }
                    if let route {
                        HStack {
                            Label(String(format: "%.2f km", route.distance / 1000), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            Spacer()
                            Text(String(format: "%.1f km/h", speed))
                                .monospacedDigit()
                        }
                        .font(.subheadline)
                        ProgressView(value: distance, total: max(cumulative.last ?? 0, 1))
                        HStack {
                            Button(isPlaying ? "Pausar" : "Reproducir") {
                                cancelSchedule()
                                if isPlaying { pause() } else { play() }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Reiniciar") { cancelSchedule(); resetPlayback() }
                                .buttonStyle(.bordered)
                        }
                    }
                    if route != nil || isScheduled {
                        DatePicker("Hora de salida", selection: $departure, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        Button(isScheduled ? "Cancelar programación" : "Programar aviso de ruta") {
                            if isScheduled { cancelSchedule() } else { schedulePreview() }
                        }
                        .disabled(isSaving)
                        .buttonStyle(.bordered)
                        if isScheduled {
                            Text("Te avisaremos a la hora indicada. Abre Waypoint para reproducir la vista previa.")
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
                    .disabled(isLoading || origin == destination)
                    Text("Vista previa de ruta. No modifica la ubicación del dispositivo.")
                        .font(.caption2).foregroundStyle(.secondary)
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
                }
            }
            .task { restoreSchedule() }
            .task {
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    if scenePhase == .active, isScheduled { restoreSchedule() }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { restoreSchedule() }
                else { pause() }
            }
            .onDisappear { pause(); lookupTask?.cancel(); request?.cancel() }
        }
    }

    private func calculate() {
        let shouldPlay = autoPlayAfterCalculation
        resetRoute()
        autoPlayAfterCalculation = shouldPlay
        let input = MKDirections.Request()
        input.source = MKMapItem(placemark: MKPlacemark(coordinate: origin.coreLocationCoordinate))
        input.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination.coreLocationCoordinate))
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
        let directions = MKDirections(request: input)
        request = directions
        let id = UUID()
        requestID = id
        isLoading = true
        lookupTask = Task { @MainActor in
            defer { if requestID == id { isLoading = false; request = nil } }
            do {
                let response = try await directions.calculate()
                guard !Task.isCancelled, requestID == id else { return }
                guard let result = response.routes.first, result.polyline.pointCount > 1 else {
                    error = "No se encontró una ruta transitable."
                    return
                }
                let line = result.polyline
                points = (0..<line.pointCount).map { line.points()[$0] }
                cumulative = [0]
                for i in 1..<points.count {
                    cumulative.append(cumulative[i-1] + points[i-1].distance(to: points[i]))
                }
                guard (cumulative.last ?? 0) > 0 else {
                    error = "La ruta no tiene longitud suficiente."
                    return
                }
                route = result
                resetPlayback()
                camera = .rect(line.boundingMapRect.insetBy(dx: -line.boundingMapRect.width * 0.18 - 100, dy: -line.boundingMapRect.height * 0.18 - 100))
                if autoPlayAfterCalculation {
                    autoPlayAfterCalculation = false
                    if let dueEntryID { RouteReminderStore.cancel(dueEntryID) }
                    dueEntryID = nil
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
        let entry = ScheduledRoute(id: UUID(), origin: origin, destination: destination, mode: mode.rawValue, departure: departure)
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
        if mode != travelMode { restoringMode = true; mode = travelMode }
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
        playbackTask = nil
        isPlaying = false
    }

    private func resetPlayback() {
        pause()
        distance = 0
        elapsed = 0
        speed = mode.speed
        marker = points.first?.coordinate
    }

    private func resetRoute() {
        pause()
        requestID = UUID()
        lookupTask?.cancel()
        request?.cancel()
        request = nil
        isLoading = false
        error = nil
        route = nil
        points = []
        cumulative = []
        resetPlayback()
    }

    private func play() {
        guard let total = cumulative.last, total > 0 else { return }
        if distance >= total { resetPlayback() }
        pause()
        isPlaying = true
        playbackTask = Task { @MainActor in
            let clock = ContinuousClock()
            var previous = clock.now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard !Task.isCancelled else { return }
                let now = clock.now
                let delta = previous.duration(to: now).components
                previous = now
                let dt = min(1, max(0, Double(delta.seconds) + Double(delta.attoseconds) / 1e18))
                elapsed += dt
                // Smooth variation for visual playback, not navigation or GPS output.
                speed = mode.speed * (1 + 0.15 * sin(elapsed / 6) + 0.05 * sin(elapsed / 2.7))
                distance = min(total, distance + speed / 3.6 * dt)
                marker = coordinate(at: distance)
                if distance >= total { pause(); return }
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
