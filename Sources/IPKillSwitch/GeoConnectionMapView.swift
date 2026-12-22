import SwiftUI

struct GeoMapDestination: Identifiable, Hashable {
    let id: String // countryCode
    let countryCode: String
    let countryName: String
    let flag: String
    let lat: Double
    let lon: Double
    let endpoints: [ActivityTargetNode]
    let hasBlocked: Bool
    let hasSuspicious: Bool
}

struct GeoConnectionMapView: View {
    let processName: String
    let originCountryCode: String
    let originIP: String
    let nodes: [ActivityTargetNode]
    @Binding var selectedNodeID: String?
    @Binding var selectedCountryCode: String?
    let isPaused: Bool

    private var destinations: [GeoMapDestination] {
        var grouped: [String: [ActivityTargetNode]] = [:]
        for node in nodes where node.isInternet {
            // Try to infer country code from node.countryCode or fallback to US for unknown external IPs
            let cc = (node.countryCode?.uppercased()).flatMap { CountryCoordinates.coordinate(for: $0) != nil ? $0 : nil }
            if let cc {
                grouped[cc, default: []].append(node)
            }
        }

        return grouped.compactMap { (cc, list) -> GeoMapDestination? in
            guard let info = CountryCoordinates.coordinate(for: cc) else { return nil }
            return GeoMapDestination(
                id: cc,
                countryCode: cc,
                countryName: info.name,
                flag: AppInfo.flagEmoji(for: cc),
                lat: info.lat,
                lon: info.lon,
                endpoints: list,
                hasBlocked: list.contains(where: { $0.isBlocked }),
                hasSuspicious: list.contains(where: { $0.isSuspicious })
            )
        }.sorted { $0.endpoints.count > $1.endpoints.count }
    }

    private var originCoord: (lat: Double, lon: Double, name: String) {
        if let info = CountryCoordinates.coordinate(for: originCountryCode) {
            return info
        }
        return (48.0, 12.0, "This Mac")
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack(alignment: .topLeading) {
                // Dark ocean background + world continents + animated great-circle arcs
                TimelineView(.animation(minimumInterval: isPaused ? 1.0 : 1.0 / 12.0, paused: isPaused)) { timeline in
                    let phase = isPaused ? 0.45 : (timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.8) / 2.8)

                    Canvas { ctx, size in
                        // Subtle lat/lon graticule grid
                        let gridColor = Color.white.opacity(0.05)
                        for lonStep in stride(from: -150.0, through: 150.0, by: 30.0) {
                            let x = project(lat: 0, lon: lonStep, width: size.width, height: size.height).x
                            var p = Path()
                            p.move(to: CGPoint(x: x, y: 0))
                            p.addLine(to: CGPoint(x: x, y: size.height))
                            ctx.stroke(p, with: .color(gridColor), lineWidth: 0.7)
                        }
                        for latStep in stride(from: -60.0, through: 60.0, by: 30.0) {
                            let y = project(lat: latStep, lon: 0, width: size.width, height: size.height).y
                            var p = Path()
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(p, with: .color(gridColor), lineWidth: 0.7)
                        }

                        // Stylized continents silhouettes
                        for continent in Self.continentPolygons {
                            var path = Path()
                            for (i, pt) in continent.enumerated() {
                                let p = project(lat: pt.0, lon: pt.1, width: size.width, height: size.height)
                                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                            }
                            path.closeSubpath()
                            ctx.fill(path, with: .color(Color(red: 0.11, green: 0.15, blue: 0.22)))
                            ctx.stroke(path, with: .color(Color.white.opacity(0.11)), lineWidth: 0.9)
                        }

                        // Origin point (This Mac)
                        let originPt = project(lat: originCoord.lat, lon: originCoord.lon, width: size.width, height: size.height)

                        // Animated arcs to each destination country
                        for (idx, dest) in destinations.enumerated() {
                            let destPt = project(lat: dest.lat, lon: dest.lon, width: size.width, height: size.height)
                            let midX = (originPt.x + destPt.x) / 2.0
                            let dist = hypot(destPt.x - originPt.x, destPt.y - originPt.y)
                            let midY = min(originPt.y, destPt.y) - min(95, max(24, dist * 0.24))
                            let control = CGPoint(x: midX, y: max(14, midY))

                            var arc = Path()
                            arc.move(to: originPt)
                            arc.addQuadCurve(to: destPt, control: control)

                            let color: Color = dest.hasBlocked ? .red : (dest.hasSuspicious ? .orange : Color(red: 0.22, green: 0.74, blue: 0.97))
                            let isSelected = selectedCountryCode == dest.countryCode
                            ctx.stroke(arc, with: .color(color.opacity(isSelected ? 0.95 : 0.60)), lineWidth: isSelected ? 2.4 : 1.5)

                            if !isPaused {
                                let t = (phase + Double(idx) * 0.21).truncatingRemainder(dividingBy: 1.0)
                                let dot = quadBezierPoint(t: t, p0: originPt, p1: control, p2: destPt)
                                ctx.fill(Path(ellipseIn: CGRect(x: dot.x - 3.2, y: dot.y - 3.2, width: 6.4, height: 6.4)), with: .color(color))
                                ctx.fill(Path(ellipseIn: CGRect(x: dot.x - 1.3, y: dot.y - 1.3, width: 2.6, height: 2.6)), with: .color(.white))
                            }
                        }

                        // Origin pulse ring
                        let pulseRadius = 6.0 + phase * 10.0
                        ctx.stroke(
                            Path(ellipseIn: CGRect(x: originPt.x - pulseRadius, y: originPt.y - pulseRadius, width: pulseRadius * 2, height: pulseRadius * 2)),
                            with: .color(Color.green.opacity(max(0, 0.75 - phase * 0.75))),
                            lineWidth: 1.4
                        )
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: originPt.x - 4.5, y: originPt.y - 4.5, width: 9, height: 9)),
                            with: .color(.green)
                        )
                    }
                }

                // Interactive Destination Pins
                ForEach(destinations) { dest in
                    let pt = project(lat: dest.lat, lon: dest.lon, width: w, height: h)
                    let color: Color = dest.hasBlocked ? .red : (dest.hasSuspicious ? .orange : Color(red: 0.22, green: 0.74, blue: 0.97))
                    let isSelected = selectedCountryCode == dest.countryCode

                    Button {
                        selectedCountryCode = isSelected ? nil : dest.countryCode
                        if let first = dest.endpoints.first {
                            selectedNodeID = first.id
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(dest.flag)
                                .font(.system(size: 11))
                            Text("\(dest.countryCode)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                            Text("\(dest.endpoints.count)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(color.opacity(0.28))
                                .foregroundColor(color)
                                .cornerRadius(3)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color(red: 0.06, green: 0.085, blue: 0.13).opacity(0.92))
                        .overlay(Capsule().stroke(isSelected ? color : color.opacity(0.55), lineWidth: isSelected ? 1.6 : 1))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .position(x: min(max(pt.x, 42), w - 42), y: min(max(pt.y, 20), h - 20))
                }

                // Top-left Legend / Summary Overlay
                HStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text("You (\(originCountryCode.isEmpty ? "Local" : originCountryCode)\(originIP.isEmpty ? "" : " • \(originIP)"))")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    Text("•")
                        .foregroundColor(.white.opacity(0.3))
                    Text("\(destinations.count) countries • \(nodes.filter { $0.isInternet }.count) internet endpoints")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Color(red: 0.22, green: 0.74, blue: 0.97))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(red: 0.055, green: 0.075, blue: 0.115).opacity(0.88))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.1), lineWidth: 1))
                .cornerRadius(7)
                .padding(10)

                if destinations.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "globe.europe.africa.fill")
                            .font(.system(size: 26))
                            .foregroundColor(.white.opacity(0.35))
                        Text("No geolocated internet connections for \(processName) yet")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Color(red: 0.038, green: 0.052, blue: 0.082))
    }

    private func project(lat: Double, lon: Double, width: CGFloat, height: CGFloat) -> CGPoint {
        let x = CGFloat((lon + 180.0) / 360.0) * width
        let clampedLat = min(82.0, max(-62.0, lat))
        let y = CGFloat((82.0 - clampedLat) / 144.0) * height
        return CGPoint(x: x, y: y)
    }

    private func quadBezierPoint(t: Double, p0: CGPoint, p1: CGPoint, p2: CGPoint) -> CGPoint {
        let u = 1.0 - t
        let x = u * u * p0.x + 2 * u * t * p1.x + t * t * p2.x
        let y = u * u * p0.y + 2 * u * t * p1.y + t * t * p2.y
        return CGPoint(x: x, y: y)
    }

    // Simplified vector continent outlines (lat, lon)
    private static let continentPolygons: [[(Double, Double)]] = [
        // North America
        [(70, -162), (71, -130), (62, -92), (55, -60), (44, -64), (30, -81), (25, -80), (26, -97), (15, -88), (8, -79), (19, -105), (32, -117), (49, -125), (60, -149)],
        // South America
        [(11, -74), (9, -61), (-5, -35), (-23, -43), (-38, -57), (-54, -68), (-52, -74), (-18, -71), (-5, -81), (6, -77)],
        // Europe
        [(36, -9), (43, -9), (49, -5), (58, -5), (60, 5), (71, 26), (68, 40), (55, 42), (46, 38), (41, 29), (38, 22), (44, 13), (40, 18), (44, 7), (36, -5)],
        // Africa
        [(35, -6), (37, 10), (31, 32), (12, 44), (2, 45), (-11, 40), (-26, 33), (-34, 20), (-22, 14), (-5, 11), (5, 2), (5, -10), (15, -17), (28, -13)],
        // Asia
        [(41, 29), (46, 40), (68, 42), (73, 85), (70, 140), (65, 175), (52, 141), (40, 129), (31, 122), (21, 108), (10, 106), (1, 103), (16, 97), (22, 88), (8, 77), (23, 68), (25, 56), (13, 44), (29, 35), (37, 35)],
        // Australia
        [(-12, 131), (-11, 142), (-25, 153), (-38, 148), (-35, 136), (-34, 115), (-22, 114), (-15, 124)],
        // Greenland
        [(60, -45), (72, -55), (82, -32), (73, -20), (63, -40)]
    ]
}
