import MapKit
import SwiftUI

@MainActor
enum MultiStopDirections {
    struct Result {
        let routes: [MKRoute]
        let points: [MKMapPoint]
        let bounds: MKMapRect
        let segmentEnds: [Int]
        let alternativeCount: Int
    }

    static func calculate(waypoints: [SelectedCoordinate], transport: MKDirectionsTransportType, alternative: Int = 0) async throws -> Result {
        guard waypoints.count >= 2 else { throw Failure.noRoute }
        var routes: [MKRoute] = []
        var points: [MKMapPoint] = []
        var bounds = MKMapRect.null
        var segmentEnds: [Int] = []
        var alternativeCount = 1
        for index in 1..<waypoints.count {
            try Task.checkCancellation()
            if waypoints[index - 1] == waypoints[index] { segmentEnds.append(max(0, points.count - 1)); continue }
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: waypoints[index - 1].coreLocationCoordinate))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: waypoints[index].coreLocationCoordinate))
            request.transportType = transport
            request.requestsAlternateRoutes = waypoints.count == 2
            let result = try await MKDirections(request: request).calculate()
            guard !result.routes.isEmpty else { throw Failure.noRoute }
            if waypoints.count == 2 { alternativeCount = result.routes.count }
            let chosen = waypoints.count == 2 ? min(max(0, alternative), result.routes.count - 1) : 0
            let route = result.routes[chosen]
            guard route.polyline.pointCount > 1 else { throw Failure.noRoute }
            routes.append(route)
            let polyline = route.polyline
            bounds = bounds.union(polyline.boundingMapRect)
            for i in 0..<polyline.pointCount {
                let point = polyline.points()[i]
                if let last = points.last, last.x == point.x, last.y == point.y { continue }
                points.append(point)
            }
            segmentEnds.append(max(0, points.count - 1))
        }
        guard !routes.isEmpty, points.count > 1 else { throw Failure.noRoute }
        return Result(routes: routes, points: points, bounds: bounds, segmentEnds: segmentEnds, alternativeCount: alternativeCount)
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
