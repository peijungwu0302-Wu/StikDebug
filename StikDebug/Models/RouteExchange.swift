import Foundation

struct RouteExchange: Identifiable {
    let url: URL
    var id: URL { url }

    static func json(_ source: SavedRoute) throws -> Data {
        var route = source
        route.id = UUID()
        route.isFavorite = false
        route.lastUsedAt = nil
        route.createdAt = Date(timeIntervalSince1970: 0)
        route.updatedAt = route.createdAt
        return try JSONEncoder().encode(route)
    }

    static func decode(_ data: Data) throws -> SavedRoute? {
        guard let object = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [String: Any],
              object["resolvedGeometry"] != nil else { return nil }
        var route = try JSONDecoder().decode(SavedRoute.self, from: data)
        let points = route.resolvedGeometry.coordinates
        guard route.waypoints.count >= 2, route.waypoints.allSatisfy(\.isValid),
              points.count >= 2, points.allSatisfy(\.isValid), !route.navigationGeometryNeedsRecalculation,
              (PlaybackSpeedPolicy.minimum...PlaybackSpeedPolicy.maximum).contains(route.preferredSpeedKmh)
        else { throw CocoaError(.fileReadCorruptFile) }
        route.resolvedGeometry = RouteGeometry(coordinates: points)
        guard route.totalDistance > 0 else { throw CocoaError(.fileReadCorruptFile) }
        route.playbackMode = route.playbackMode.normalized(isClosedLoop: route.isClosedLoop)
        return route
    }

    static func read(_ url: URL) throws -> SavedRoute? {
        guard url.pathExtension.lowercased() == "json" else { return nil }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try decode(CoordinateImportParser.readFile(url))
    }

    static func gpx(_ route: SavedRoute) -> String {
        let name = route.name.unicodeScalars.filter { $0.value >= 32 && $0.value != 65534 && $0.value != 65535 }
            .map { String($0) }.joined().replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let track = route.resolvedGeometry.coordinates.map {
            "<trkpt lat=\"\($0.latitude)\" lon=\"\($0.longitude)\"/>"
        }.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="RouteLocation" xmlns="http://www.topografix.com/GPX/1/1">
        <trk><name>\(name)</name><trkseg>\(track)</trkseg></trk></gpx>
        """
    }

    init(route: SavedRoute, asGPX: Bool) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Route-\(UUID().uuidString)")
            .appendingPathExtension(asGPX ? "gpx" : "json")
        let data = asGPX ? Data(Self.gpx(route).utf8) : try Self.json(route)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        url = file
    }
}
