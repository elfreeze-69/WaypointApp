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
                let result = try await MultiStopDirections.calculate(waypoints: waypoints, transport: input.transportType, alternative: alternativeIndex)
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
                alternativeCount = result.alternativeCount
                alternativeIndex = min(alternativeIndex, max(0, alternativeCount - 1))
                rebuildStopMarkers(segmentEnds: result.segmentEnds)
                route = first
                bands = RoutePlanningTools.speedBands(routes: result.routes, total: cumulative.last ?? 0)
                resetPlayback()
                if let request = studioRequest { applyStudioTiming(request); studioRequest = nil }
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
        let entry = ScheduledRoute(id: UUID(), origin: origin, destination: destination, mode: mode.rawValue, departure: departure, carMinimum: carMinimum, carMaximum: carMaximum, stops: stops, automaticSpeed: automaticSpeed, studio: currentStudioPlan)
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
        if let plan = entry.studio { applyStudioOptions(plan) } else { stopWaits = [] }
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
        if isPlaying { model.routePlaybackTask?.cancel() }
    }
    func resetPlayback() {
        pause()
        distance = 0
        elapsed = 0
        finishedStops = []
        studioStartDate = nil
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
        stopMarkers = []
        RouteCheckpoint.clear()
        checkpointAvailable = false
        routeDistance = 0
        points = []
        cumulative = []
        resetPlayback()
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
        else if stops.count < 8 { stops.append(selection); stopWaits.append(0) }
        camera = .region(MKCoordinateRegion(center: selection.coreLocationCoordinate, latitudinalMeters: 3000, longitudinalMeters: 3000))
    }

    func replan(to selection: SelectedCoordinate, resume: Bool = false) {
        guard !isPlaying else { return }
        let current = marker.map { SelectedCoordinate($0) } ?? origin
        cancelSchedule()
        origin = current
        destination = selection
        stops = []
        stopWaits = []
        alternativeIndex = 0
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
            holdDeparture: holdOriginUntilDeparture && distance == 0 && departure > Date() ? departure : nil,
            studio: currentStudioPlan, stopMarkers: stopMarkers, finishedStops: Array(finishedStops)).save()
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
        if let plan = saved.studio { applyStudioOptions(plan) }
        stopMarkers = saved.stopMarkers ?? []
        finishedStops = Set(saved.finishedStops ?? [])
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
