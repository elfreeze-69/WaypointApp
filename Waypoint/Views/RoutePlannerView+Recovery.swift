import MapKit
import SwiftUI

@MainActor
extension RoutePlannerView {
    func offerRecovery() {
        guard smartRecovery, !recoveryOffered else { return }
        recoveryOffered = true
        RouteStudioStore.shared.event("Prueba interrumpida; punto de recuperación guardado.")
        error = "Conexión interrumpida. Smart Recovery ha conservado el progreso. Comprueba la preparación y pulsa Reanudar."
    }
}
