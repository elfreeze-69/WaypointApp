import MapKit
import SwiftUI

@MainActor
extension RoutePlannerView {
    func play(allowExistingSession: Bool = false) {
        guard !isPlaying, model.routePlaybackTask == nil, (scenePhase == .active || (allowExistingSession && model.simulatedCoordinate != nil)),
              let total = cumulative.last, total > 0 else { return }
        if distance >= total { resetPlayback() }
        guard let start = coordinate(at: distance) else { return }
        let plannedDeparture: Date? = holdOriginUntilDeparture && distance == 0 && departure > Date() ? departure : nil
        let initialCoordinate = plannedDeparture != nil ? origin : SelectedCoordinate(start)
        let id = UUID()
        isPlaying = true
        recoveryOffered = false
        error = nil
        lastVerified = nil
        if arrivalAlert { Task { await RoutePlanningTools.requestArrivalPermission() } }
        model.routePlaybackTaskID = id
        model.routePlaybackTask = Task { @MainActor in
            var completed = false
            defer {
                waitingUntil = nil
                stopWaiting = false
                model.endRoutePlayback(id: id, completed: completed)
                let didFinish = completed
                Task { await RouteLiveActivity.shared.finish(completed: didFinish) }
                if completed {
                    RouteCheckpoint.clear()
                    checkpointAvailable = false
                    recordStudioCompletion(total: total)
                    if finishAction == .returnHome { returnPending = true }
                    if finishAction == .stop { Task { await model.stopSimulation() } }
                    if arrivalAlert { Task { await RoutePlanningTools.notifyArrival() } }
                } else { saveCheckpoint() }
                isPlaying = false
                if model.routePlaybackTaskID == id {
                    model.routePlaybackTask = nil
                    model.routePlaybackTaskID = nil
                }
            }
            guard await model.beginRoutePlayback(id: id, at: initialCoordinate) else {
                if !Task.isCancelled {
                    error = "No se pudo iniciar. Activa una sesión de Waypoint y comprueba la conexión."
                }
                return
            }
            lastVerified = Date()
            if studioStartDate == nil { studioStartDate = Date() }
            RouteStudioStore.shared.event("Ruta iniciada: " + studioName)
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
            if UserDefaults.standard.object(forKey: "route.departureAlert") as? Bool ?? true { await StudioAlerts.notify(title: "Waypoint", body: "Ruta iniciada: " + studioName) }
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
                var next = min(total, distance + speed / 3.6 * dt)
                let stopIndex = stopMarkers.indices.first { !finishedStops.contains($0) && stopMarkers[$0].distance >= distance - 0.1 && stopMarkers[$0].distance <= next && stopMarkers[$0].minutes > 0 }
                if let stopIndex { next = stopMarkers[stopIndex].distance }
                guard let point = coordinate(at: next) else { return }
                let target = next >= total ? destination : SelectedCoordinate(point)
                guard await model.writeRoutePoint(target, id: id) else {
                    if !Task.isCancelled { error = "Ruta interrumpida. Verifica la conexión antes de continuar."; offerRecovery() }
                    return
                }
                distance = next
                marker = target.coreLocationCoordinate
                lastVerified = Date()
                if elapsed - lastCheckpoint >= 5 { saveCheckpoint() }
                await RouteLiveActivity.shared.update(distance: distance, total: total, speed: speed)
                if let stopIndex {
                    guard await waitAtStudioStop(index: stopIndex, coordinate: target, id: id, total: total) else { return }
                    finishedStops.insert(stopIndex)
                    saveCheckpoint()
                    previous = clock.now
                }
                if distance >= total { completed = true; return }
            }
        }
    }
}
