import MapKit
import SwiftUI

@MainActor
extension RoutePlannerView {
    var currentStudioPlan: StudioRoute {
        StudioRoute(id: studioID, name: studioName, symbol: studioSymbol, color: studioColor,
            origin: origin, destination: destination, stops: stops,
            waits: stops.indices.map { $0 < stopWaits.count ? stopWaits[$0] : 0 },
            mode: mode.rawValue, automatic: automaticSpeed, carMinimum: carMinimum,
            carMaximum: carMaximum, finish: finishAction, returnWait: returnWait,
            alternative: alternativeIndex)
    }
    var remainingStopSeconds: Double {
        let stopsRemaining = stopMarkers.indices.filter { !finishedStops.contains($0) }
        return stopsRemaining.reduce(0.0) { result, i in
            if stopWaiting, i == stopsRemaining.first, let waitingUntil {
                return result + max(0, waitingUntil.timeIntervalSinceNow)
            }
            return result + Double(stopMarkers[i].minutes * 60)
        }
    }
    func applyStudioOptions(_ plan: StudioRoute) {
        studioID = plan.id
        studioName = plan.name
        studioSymbol = plan.symbol
        studioColor = plan.color
        stopWaits = plan.stops.indices.map { $0 < plan.waits.count ? min(1440, max(0, plan.waits[$0])) : 0 }
        finishAction = plan.finish
        returnWait = min(1440, max(0, plan.returnWait))
        alternativeIndex = max(0, plan.alternative)
    }
    func loadStudioPlan(_ request: StudioRequest) {
        guard !isPlaying, request.plan.valid, let travel = TravelMode(rawValue: request.plan.mode) else { return }
        cancelSchedule()
        resetRoute()
        let plan = request.plan
        origin = plan.origin
        destination = plan.destination
        stops = plan.stops
        applyStudioOptions(plan)
        if mode != travel { restoringMode = true; mode = travel }
        automaticSpeed = plan.automatic
        carMinimum = min(130, max(5, plan.carMinimum))
        carMaximum = min(130, max(carMinimum, plan.carMaximum))
        studioRequest = request
        calculate()
    }
    func applyStudioTiming(_ request: StudioRequest) {
        if let arrival = request.arrival {
            targetArrival = arrival
            useTargetArrival = true
            departure = max(Date(), arrival.addingTimeInterval(-remainingSeconds))
            if arrival.timeIntervalSinceNow < remainingSeconds {
                error = "La hora de llegada no es viable con la duración estimada."
                return
            }
        } else if let start = request.departure { departure = max(Date(), start) }
        if request.arrival != nil || request.departure != nil { holdOriginUntilDeparture = true }
        if request.arm { schedulePreview() }
    }
    func rebuildStopMarkers(segmentEnds: [Int]) {
        stopMarkers = stops.indices.compactMap { i in
            guard i < segmentEnds.count, cumulative.indices.contains(segmentEnds[i]) else { return nil }
            return StudioStopMarker(distance: cumulative[segmentEnds[i]], minutes: i < stopWaits.count ? stopWaits[i] : 0)
        }
    }
    func waitAtStudioStop(index: Int, coordinate: SelectedCoordinate, id: UUID, total: Double) async -> Bool {
        guard stopMarkers.indices.contains(index) else { return false }
        let deadline = Date().addingTimeInterval(Double(stopMarkers[index].minutes * 60))
        waitingUntil = deadline
        stopWaiting = true
        speed = 0
        RouteStudioStore.shared.event("Parada " + String(index + 1))
        defer { waitingUntil = nil; stopWaiting = false }
        while Date() < deadline {
            guard !Task.isCancelled, await model.writeRoutePoint(coordinate, id: id) else {
                if !Task.isCancelled { error = "Conexión interrumpida durante la parada." }
                return false
            }
            lastVerified = Date()
            await RouteLiveActivity.shared.update(distance: distance, total: total, speed: 0, waiting: true)
            do { try await Task.sleep(for: .seconds(1)) } catch { return false }
        }
        return true
    }
    func recordStudioCompletion(total: Double) {
        RouteStudioStore.shared.record(currentStudioPlan, distance: total, seconds: studioStartDate.map { Date().timeIntervalSince($0) } ?? elapsed)
    }
    func startReturnLeg() {
        returnPending = false
        let reversedStops = Array(stops.reversed())
        let reversedWaits = Array(stopWaits.reversed())
        let oldOrigin = origin
        origin = destination
        destination = oldOrigin
        stops = reversedStops
        stopWaits = reversedWaits
        finishAction = .keep
        alternativeIndex = 0
        holdOriginUntilDeparture = returnWait > 0
        departure = Date().addingTimeInterval(Double(returnWait * 60))
        autoPlayAfterCalculation = true
        calculate()
    }
    func reverseStudioPlan() {
        guard !isPlaying else { return }
        cancelSchedule()
        resetRoute()
        let old = origin
        origin = destination
        destination = old
        stops.reverse()
        stopWaits.reverse()
        alternativeIndex = 0
        calculate()
    }
    var studioTools: some View {
        VStack(spacing: 10) {
            HStack {
                Button { showRouteLibrary = true } label: { Label("Biblioteca", systemImage: "books.vertical") }
                Spacer()
                Button { reverseStudioPlan() } label: { Label("Invertir", systemImage: "arrow.left.arrow.right") }
                Spacer()
                Button { showStudioOptions = true } label: { Image(systemName: "slider.horizontal.3") }
            }.buttonStyle(.bordered)
            .disabled(isPlaying || isLoading)
            if alternativeCount > 1 {
                Picker("Alternativa", selection: $alternativeIndex) {
                    ForEach(0..<alternativeCount, id: \.self) { Text("Ruta " + String($0 + 1)).tag($0) }
                }.onChange(of: alternativeIndex) { _, _ in if !isPlaying && !isLoading { calculate() } }
                .disabled(isPlaying || isLoading)
            }
        }
    }
    var studioViewMenu: some View {
        Menu {
            Button("Panel normal", systemImage: "rectangle.bottomthird.inset.filled") { displayMode = 0 }
            Button("Compacto", systemImage: "rectangle.compress.vertical") { displayMode = 1 }
            Button("Pantalla completa", systemImage: "arrow.up.left.and.arrow.down.right") { displayMode = 2 }
            Button(dynamic3D ? "Desactivar vista 3D" : "Vista 3D", systemImage: "view.3d") {
                dynamic3D.toggle()
                if dynamic3D { updateStudioCamera() } else { frameRoute() }
            }
            Button("Ver recorrido", systemImage: "map") { dynamic3D = false; frameRoute() }
        } label: { Image(systemName: "ellipsis.circle") }
    }
    var studioCompactPanel: some View {
        VStack(spacing: 8) {
            HStack {
                Text(String(format: "%.1f km/h", speed)).font(.title2.monospacedDigit().weight(.semibold))
                Spacer()
                if let waitingUntil { Text(waitingUntil, style: .timer).monospacedDigit() }
                else { Text(Date().addingTimeInterval(remainingSeconds), style: .time).monospacedDigit() }
                Button { displayMode = 0 } label: { Image(systemName: "chevron.up.circle.fill").font(.title2) }
            }
            ProgressView(value: distance, total: max(cumulative.last ?? 0, 1))
            if displayMode == 1 { studioTimeline }
            if hasRoute {
                Button(isPlaying ? "Pausar" : "Iniciar / reanudar") { if isPlaying { pause() } else { play() } }
                    .buttonStyle(.borderedProminent)
            }
        }.padding(12).modifier(RouteGlassPanel())
    }
    var studioTimeline: some View {
        VStack(alignment: .leading, spacing: 5) {
            let start = waitingUntil ?? (holdOriginUntilDeparture && distance == 0 ? max(departure, Date()) : Date())
            Label("Cronología estimada", systemImage: "clock").font(.caption.weight(.semibold))
            Text("Salida / continuación: " + start.formatted(date: .omitted, time: .shortened)).font(.caption)
            if !stops.isEmpty { Text("Paradas: " + String(stops.count) + " · " + String(stopWaits.reduce(0, +)) + " min de espera").font(.caption) }
            Text("Llegada: " + start.addingTimeInterval(remainingSeconds).formatted(date: .omitted, time: .shortened)).font(.caption)
        }.frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.secondary)
    }
    var studioOptions: some View {
        NavigationStack {
            Form {
                Section("Biblioteca") {
                    TextField("Nombre de la ruta", text: $studioName)
                    Picker("Icono", selection: $studioSymbol) {
                        ForEach(["map.fill", "house.fill", "graduationcap.fill", "car.fill", "star.fill", "briefcase.fill"], id: \.self) { Label($0, systemImage: $0).tag($0) }
                    }
                    Picker("Color", selection: $studioColor) {
                        ForEach(["Azul", "Morado", "Verde", "Naranja"], id: \.self) { Text($0).tag($0) }
                    }
                    Button("Guardar ruta") {
                        RouteStudioStore.shared.save(currentStudioPlan)
                        showStudioOptions = false
                    }.disabled(!currentStudioPlan.valid || studioName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section("Al finalizar") {
                    Picker("Acción", selection: $finishAction) {
                        ForEach(RouteFinishAction.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if finishAction == .returnHome {
                        Stepper("Esperar antes de volver: " + String(returnWait) + " min", value: $returnWait, in: 0...1440, step: 5)
                    }
                }
            }.navigationTitle("Opciones de ruta")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { showStudioOptions = false } } }
        }
    }
    var studioStopEditor: some View {
        NavigationStack {
            List {
                ForEach(stops.indices, id: \.self) { i in
                    VStack(alignment: .leading) {
                        Text("Parada " + String(i + 1)).font(.headline)
                        Text(String(format: "%.5f, %.5f", stops[i].latitude, stops[i].longitude)).font(.caption)
                        Stepper("Espera: " + String(i < stopWaits.count ? stopWaits[i] : 0) + " min", value: Binding(get: {
                            i < stopWaits.count ? stopWaits[i] : 0
                        }, set: { value in
                            while stopWaits.count < stops.count { stopWaits.append(0) }
                            stopWaits[i] = value
                        }), in: 0...1440)
                    }
                }.onDelete { offsets in
                    cancelSchedule()
                    resetRoute()
                    while stopWaits.count < stops.count { stopWaits.append(0) }
                    stops.remove(atOffsets: offsets)
                    stopWaits.remove(atOffsets: offsets)
                }.onMove { offsets, target in
                    cancelSchedule()
                    resetRoute()
                    while stopWaits.count < stops.count { stopWaits.append(0) }
                    stops.move(fromOffsets: offsets, toOffset: target)
                    stopWaits.move(fromOffsets: offsets, toOffset: target)
                }
                Button("Añadir parada") {
                    showStopEditor = false
                    endpoint = .stop
                    showPlacePicker = true
                }.disabled(stops.count >= 8)
            }.navigationTitle("Paradas")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                    ToolbarItem(placement: .confirmationAction) { Button("Listo") { showStopEditor = false; if origin != destination || !stops.isEmpty { calculate() } } }
                }
        }
    }
}
