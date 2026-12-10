import Foundation

extension AppModel {
    /// Acquire exclusive ownership of an already authorized developer location session.
    func beginRoutePlayback(id: UUID, at coordinate: SelectedCoordinate) async -> Bool {
        guard routePlaybackID == nil, !isChangingSimulation, !isPreparing,
              !isCellularLaunchRunning, !cellularHandoffState.pausesLocationWrites,
              coordinate.isValid else { return false }

        if simulatedCoordinate == nil {
            // Cellular requires the original guided setup; never bypass it.
            guard CellularPathMonitor.shared.activeConnection == .wifi else { return false }
            await startSimulation(at: coordinate)
        }

        guard !Task.isCancelled, routePlaybackID == nil, !isChangingSimulation,
              let sessionID = simulationSessionID, simulatedCoordinate != nil,
              !cellularHandoffState.pausesLocationWrites else { return false }
        routePlaybackID = id
        resendTask?.cancel()
        resendTask = nil
        await bridge.waitUntilIdle()
        guard !Task.isCancelled, routePlaybackID == id, simulationSessionID == sessionID else {
            endRoutePlayback(id: id)
            return false
        }
        return await writeRoutePoint(coordinate, id: id)
    }

    /// Keep a single session for all route points, not a new connection per point.
    func writeRoutePoint(_ coordinate: SelectedCoordinate, id: UUID) async -> Bool {
        guard routePlaybackID == id, let sessionID = simulationSessionID,
              !isChangingSimulation, !cellularHandoffState.pausesLocationWrites,
              simulatedCoordinate != nil, coordinate.isValid else { return false }
        if case .succeeded = cellularHandoffState,
           !CellularPathMonitor.shared.isCellularOnly() {
            cellularHandoffState = .failed("La red ha cambiado. Verifica la conexión antes de continuar.")
            return false
        }
        isChangingSimulation = true
        defer { isChangingSimulation = false }
        do {
            try await bridge.setLocation(coordinate)
            guard routePlaybackID == id, simulationSessionID == sessionID else { return false }
            simulatedCoordinate = coordinate
            SimulationNotificationMonitor.shared.recordHeartbeat(for: sessionID)
            return true
        } catch {
            guard simulationSessionID == sessionID else { return false }
            simulationConnectionFailed(error, notificationSessionID: sessionID)
            return false
        }
    }

    /// Return to the ordinary stationary keepalive at the last confirmed point.
    func endRoutePlayback(id: UUID, completed: Bool = false) {
        guard routePlaybackID == id else { return }
        routePlaybackID = nil
        guard let sessionID = simulationSessionID,
              let coordinate = simulatedCoordinate else { return }
        if completed { publishSimulationEvent(.moved, coordinate: coordinate) }
        beginResendLoop(for: sessionID)
    }
}
