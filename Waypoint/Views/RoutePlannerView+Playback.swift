import MapKit
import SwiftUI

@MainActor
extension RoutePlannerView {
    func calculate() {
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
                bands = RoutePlanningTools.speedBands(routes: result.routes, total: cumulative.last ?? 0)
                resetPlayback()
                saveCheckpoint()
                camera = .rect(result.bounds.insetBy(dx: -result.bounds.width * 0.18 - 100, dy: -result.bounds.height * 0.18 - 100))
                if autoPlayAfterCalculation {
                    autoPlayAfterCalculation = false
                    play()
                }
            } catch {
                guard !Task.isCancelled, requestID == id else { return }
                autoPlayAfterCalculation = false
                self.error = "No se pudo calcular la ruta: " + error.localizedDescription
            }
        }
    }
    func cancelSchedule() {
        if let scheduledID { RouteReminderStore.cancel(scheduledID) }
        scheduledID = nil
        isScheduled = false
    }
    func schedulePreview() {
        guard hasRoute, !isSaving else { return }
        let entry = ScheduledRoute(id: UUID(), origin: origin, destination: destination, mode: mode.rawValue, departure: departure, carMinimum: carMinimum, carMaximum: carMaximum, stops: stops, automaticSpeed: automaticSpeed)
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
    func restoreSchedule() {
        guard let entry = RouteReminderStore.current,
              let travelMode = TravelMode(rawValue: entry.mode) else { return }
        if dueEntryID == entry.id && isLoading { return }
        if checkpointAvailable && !hasRoute && entry.departure > Date() {
            scheduledID = entry.id
            isScheduled = true
            departure = entry.departure
            return
        }
        if scheduledID == entry.id, entry.departure > Date() { return }
        origin = entry.origin
        destination = entry.destination
        stops = entry.stops ?? []
        if mode != travelMode { restoringMode = true; mode = travelMode }
        if let low = entry.carMinimum, let high = entry.carMaximum {
            carMinimum = min(130, max(5, low)); carMaximum = min(130, max(carMinimum, high))
        }
        if let automatic = entry.automaticSpeed { automaticSpeed = automatic }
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
    func pause() {
        playbackTask?.cancel()
    }
    func resetPlayback() {
        pause()
        distance = 0
        elapsed = 0
        speed = mode == .driving ? (automaticSpeed ? (bands.first?.speed ?? 40) : (carMinimum + carMaximum) / 2) : mode.speed
        lastCheckpoint = -10
        lastVerified = nil
        marker = points.first?.coordinate
    }
    func resetRoute() {
        pause()
        requestID = UUID()
        lookupTask?.cancel()

        isLoading = false
        error = nil
        route = nil
        routeLines = []
        bands = []
        RouteCheckpoint.clear()
        checkpointAvailable = false
        routeDistance = 0
        points = []
        cumulative = []
        resetPlayback()
    }
    func play() {
        guard !isPlaying, scenePhase == .active,
              let total = cumulative.last, total > 0 else { return }
        if distance >= total { resetPlayback() }
        guard let start = coordinate(at: distance) else { return }
        let plannedDeparture: Date? = holdOriginUntilDeparture && distance == 0 && departure > Date() ? departure : nil
        let initialCoordinate = plannedDeparture != nil ? origin : SelectedCoordinate(start)
        let id = UUID()
        isPlaying = true
        error = nil
        lastVerified = nil
        if arrivalAlert { Task { await RoutePlanningTools.requestArrivalPermission() } }
        playbackTask = Task { @MainActor in
            var completed = false
            defer {
                waitingUntil = nil
                model.endRoutePlayback(id: id, completed: completed)
                let didFinish = completed
                Task { await RouteLiveActivity.shared.finish(completed: didFinish) }
                if completed {
                    RouteCheckpoint.clear()
                    checkpointAvailable = false
                    if arrivalAlert { Task { await RoutePlanningTools.notifyArrival() } }
                } else { saveCheckpoint() }
                isPlaying = false
                playbackTask = nil
            }
            guard await model.beginRoutePlayback(id: id, at: initialCoordinate) else {
                if !Task.isCancelled {
                    error = "No se pudo iniciar. Activa una sesión de Waypoint y comprueba la conexión."
                }
                return
            }
            lastVerified = Date()
            marker = initialCoordinate.coreLocationCoordinate
            if let dueEntryID { RouteReminderStore.cancel(dueEntryID) }
            dueEntryID = nil
            cancelSchedule()
            waitingUntil = plannedDeparture
            if plannedDeparture != nil { speed = 0 }
            saveCheckpoint()
            await RouteLiveActivity.shared.start(mode: mode.rawValue, total: total, waiting: plannedDeparture != nil)
            if let deadline = plannedDeparture {
                while Date() < deadline {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard !Task.isCancelled else { return }
                    if Date() >= deadline { break }
                    guard await model.writeRoutePoint(origin, id: id) else {
                        if !Task.isCancelled { error = "Espera interrumpida. Verifica la conexión y vuelve a iniciar." }
                        return
                    }
                    lastVerified = Date()
                    await RouteLiveActivity.shared.update(distance: 0, total: total, speed: 0, waiting: true)
                }
                waitingUntil = nil
                guard !Task.isCancelled else { return }
                await RouteLiveActivity.shared.update(distance: 0, total: total, speed: 0, force: true)
            }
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
                if mode == .driving && automaticSpeed {
                    let target = RoutePlanningTools.band(at: distance, bands: bands)?.speed ?? 40
                    speed += min(5 * dt, max(-9 * dt, target - speed))
                } else {
                    speed = mode == .driving ? (carMinimum + carMaximum) / 2 + (carMaximum - carMinimum) / 2 * min(1, max(-1, variation * 5)) : mode.speed * (1 + variation)
                }
                let next = min(total, distance + speed / 3.6 * dt)
                guard let point = coordinate(at: next) else { return }
                let target = next >= total ? destination : SelectedCoordinate(point)
                guard await model.writeRoutePoint(target, id: id) else {
                    if !Task.isCancelled { error = "Ruta interrumpida. Verifica la conexión antes de continuar." }
                    return
                }
                distance = next
                marker = target.coreLocationCoordinate
                lastVerified = Date()
                if elapsed - lastCheckpoint >= 5 { saveCheckpoint() }
                await RouteLiveActivity.shared.update(distance: distance, total: total, speed: speed)
                if distance >= total { completed = true; return }
            }
        }
    }
    func coordinate(at meters: Double) -> CLLocationCoordinate2D? {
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

    func selectPlace(_ selection: SelectedCoordinate) {
        if changingDestination {
            changingDestination = false
            if isPlaying { pendingDestination = selection; pause() }
            else { replan(to: selection) }
            return
        }
        guard !isPlaying else { return }
        resetRoute()
        if endpoint == .origin { origin = selection }
        else if endpoint == .destination { destination = selection }
        else if stops.count < 8 { stops.append(selection) }
        camera = .region(MKCoordinateRegion(center: selection.coreLocationCoordinate, latitudinalMeters: 3000, longitudinalMeters: 3000))
    }

    func replan(to selection: SelectedCoordinate, resume: Bool = false) {
        guard !isPlaying else { return }
        let current = marker.map { SelectedCoordinate($0) } ?? origin
        cancelSchedule()
        origin = current
        destination = selection
        stops = []
        autoPlayAfterCalculation = resume
        calculate()
    }

    func frameRoute() {
        guard let first = routeLines.first else { return }
        let bounds = routeLines.dropFirst().reduce(first.boundingMapRect) { $0.union($1.boundingMapRect) }
        camera = .rect(bounds.insetBy(dx: -bounds.width * 0.18 - 100, dy: -bounds.height * 0.18 - 100))
    }

    func saveCheckpoint() {
        guard hasRoute, distance < (cumulative.last ?? 0) else { return }
        RouteCheckpoint(origin: origin, destination: destination, stops: stops,
            mode: mode.rawValue, coordinates: points.map { SelectedCoordinate($0.coordinate) },
            bands: bands, distance: distance, elapsed: elapsed, carMinimum: carMinimum,
            carMaximum: carMaximum, automatic: automaticSpeed,
            holdDeparture: holdOriginUntilDeparture && distance == 0 && departure > Date() ? departure : nil).save()
        lastCheckpoint = elapsed
        checkpointAvailable = true
    }

    func restoreCheckpoint() {
        guard !isPlaying, let saved = RouteCheckpoint.current,
              let travelMode = TravelMode(rawValue: saved.mode),
              saved.coordinates.count > 1,
              saved.coordinates.allSatisfy(\.isValid) else { return }
        resetRoute()
        origin = saved.origin
        destination = saved.destination
        stops = saved.stops
        if mode != travelMode { restoringMode = true; mode = travelMode }
        carMinimum = min(130, max(5, saved.carMinimum))
        carMaximum = min(130, max(carMinimum, saved.carMaximum))
        automaticSpeed = saved.automatic
        holdOriginUntilDeparture = saved.holdDeparture != nil
        if let planned = saved.holdDeparture { departure = max(planned, Date()) }
        bands = saved.bands
        points = saved.coordinates.map { MKMapPoint($0.coreLocationCoordinate) }
        let coordinates = saved.coordinates.map(\.coreLocationCoordinate)
        routeLines = [MKPolyline(coordinates: coordinates, count: coordinates.count)]
        cumulative = [0]
        for i in 1..<points.count { cumulative.append(cumulative[i-1] + points[i-1].distance(to: points[i])) }
        routeDistance = cumulative.last ?? 0
        distance = min(max(0, saved.distance), routeDistance)
        elapsed = max(0, saved.elapsed)
        speed = mode == .driving ? (automaticSpeed ? (RoutePlanningTools.band(at: distance, bands: bands)?.speed ?? 40) : (carMinimum + carMaximum) / 2) : mode.speed
        marker = coordinate(at: distance)
        frameRoute()
        saveCheckpoint()
    }
}
