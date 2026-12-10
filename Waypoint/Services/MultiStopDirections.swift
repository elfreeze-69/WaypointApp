import MapKit
import SwiftUI

@MainActor
enum MultiStopDirections {
    struct Result {
        let routes: [MKRoute]
        let points: [MKMapPoint]
        let bounds: MKMapRect
    }

    static func calculate(waypoints: [SelectedCoordinate], transport: MKDirectionsTransportType) async throws -> Result {
        guard waypoints.count >= 2 else { throw Failure.noRoute }
        var routes: [MKRoute] = []
        var points: [MKMapPoint] = []
        var bounds = MKMapRect.null
        for index in 1..<waypoints.count {
            try Task.checkCancellation()
            if waypoints[index - 1] == waypoints[index] { continue }
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: waypoints[index - 1].coreLocationCoordinate))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: waypoints[index].coreLocationCoordinate))
            request.transportType = transport
            let result = try await MKDirections(request: request).calculate()
            guard let route = result.routes.first, route.polyline.pointCount > 1 else { throw Failure.noRoute }
            routes.append(route)
            let polyline = route.polyline
            bounds = bounds.union(polyline.boundingMapRect)
            for i in 0..<polyline.pointCount {
                let point = polyline.points()[i]
                if let last = points.last, last.x == point.x, last.y == point.y { continue }
                points.append(point)
            }
        }
        guard !routes.isEmpty, points.count > 1 else { throw Failure.noRoute }
        return Result(routes: routes, points: points, bounds: bounds)
    }

    private enum Failure: LocalizedError {
        case noRoute
        var errorDescription: String? { "No se encontró un itinerario para todos los puntos." }
    }
}

struct StopSummaryView: View {
    let count: Int
    let onRemove: () -> Void
    var body: some View {
        HStack {
            Text("Elige origen, parada o destino y toca el mapa.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            if count > 0 {
                Button(action: onRemove) {
                    Label("\(count) · Quitar", systemImage: "minus.circle")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}
