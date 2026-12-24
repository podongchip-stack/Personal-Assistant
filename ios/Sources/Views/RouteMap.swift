import MapKit
import SwiftUI

/// Draws a route. While measuring, the map follows the user; otherwise it shows the whole route.
struct RouteMap: View {
    let route: [[RoutePoint]]
    let isLive: Bool

    @State private var position: MapCameraPosition

    init(route: [[RoutePoint]], isLive: Bool = false) {
        self.route = route
        self.isLive = isLive
        _position = State(initialValue: isLive ? .userLocation(fallback: .automatic) : .automatic)
    }

    var body: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            ForEach(Array(route.enumerated()), id: \.offset) { _, points in
                MapPolyline(coordinates: points.map(\.coordinate))
                    .stroke(Color.sunday, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if isLive {
                UserAnnotation()
            }
        }
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityLabel("이동 경로 지도")
    }
}
