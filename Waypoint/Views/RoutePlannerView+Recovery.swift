import MapKit
import SwiftUI

@MainActor
extension RoutePlannerView {
    func updateStudioCamera() {
        guard dynamic3D else { return }
        let current = marker ?? origin.coreLocationCoordinate
        let ahead = coordinate(at: distance + 25) ?? current
        let dy = (ahead.latitude - current.latitude) * .pi / 180
        let dx = (ahead.longitude - current.longitude) * .pi / 180
        let heading = (atan2(dx * cos(current.latitude * .pi / 180), dy) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        withAnimation(.easeInOut(duration: 0.6)) {
            camera = .camera(MapCamera(centerCoordinate: current, distance: 1300, heading: heading, pitch: 65))
        }
    }

    func offerRecovery() {
        guard smartRecovery, !recoveryOffered else { return }
        recoveryOffered = true
        RouteStudioStore.shared.event("Prueba interrumpida; punto de recuperación guardado.")
        error = "Conexión interrumpida. Smart Recovery ha conservado el progreso. Comprueba la preparación y pulsa Reanudar."
    }
}
