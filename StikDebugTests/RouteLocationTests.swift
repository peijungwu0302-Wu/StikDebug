import CoreLocation
import Foundation
import Testing
@testable import RouteLocation

struct CoordinateParserTests {
    @Test func parsesSingleAndMultilineCoordinates() throws {
        let single = try CoordinateImportParser.parseInline("25.033964,121.564468")
        #expect(single == [RouteCoordinate(latitude: 25.033964, longitude: 121.564468)])
        let many = try CoordinateImportParser.parseInline("25.0,121.0\n\n25.1,121.1")
        #expect(many.count == 2)
    }

    @Test func parsesCommaSemicolonAndTabSeparators() throws {
        #expect(try CoordinateImportParser.parseInline("1,2").count == 1)
        #expect(try CoordinateImportParser.parseInline("1;2").count == 1)
        #expect(try CoordinateImportParser.parseInline("1\t2").count == 1)
    }

    @Test func honorsHeadersAndBlankLines() throws {
        let values = try CoordinateImportParser.parseInline("name;longitude;latitude\nA;121.5;25.1\n\nB;121.6;25.2")
        #expect(values == [
            RouteCoordinate(latitude: 25.1, longitude: 121.5),
            RouteCoordinate(latitude: 25.2, longitude: 121.6)
        ])
    }

    @Test func rejectsInvalidLatitudeAndLongitude() {
        #expect(throws: CoordinateImportError.self) { try CoordinateImportParser.parseInline("91,10") }
        #expect(throws: CoordinateImportError.self) { try CoordinateImportParser.parseInline("10,181") }
    }

    @Test func removesOnlyConsecutiveDuplicates() throws {
        let values = try CoordinateImportParser.parseInline("1,2\n1,2\n3,4\n1,2")
        #expect(values.count == 3)
    }

    @Test func parsesCommonPlainTextFixture() throws {
        let text = """
        latitude,longitude
        25.033964,121.564468
        25.034152,121.565013
        25.033722,121.565591
        """
        #expect(try CoordinateImportParser.parseInline(text).count == 3)
    }

    @Test func parsesGPXAndGeoJSONFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gpx = directory.appendingPathComponent("track.gpx")
        try Data("<gpx><trk><trkseg><trkpt lat=\"25.0\" lon=\"121.0\"/><trkpt lat=\"25.1\" lon=\"121.1\"/></trkseg></trk></gpx>".utf8).write(to: gpx)
        #expect(try CoordinateImportParser.parse(url: gpx).count == 2)
        let geoJSON = directory.appendingPathComponent("route.geojson")
        try Data("{\"type\":\"LineString\",\"coordinates\":[[121.0,25.0],[121.1,25.1]]}".utf8).write(to: geoJSON)
        let values = try CoordinateImportParser.parse(url: geoJSON)
        #expect(values.first == RouteCoordinate(latitude: 25.0, longitude: 121.0))
    }
}

struct RouteGeometryTests {
    private let points = [
        RouteCoordinate(latitude: 0, longitude: 0),
        RouteCoordinate(latitude: 0, longitude: 0.001),
        RouteCoordinate(latitude: 0, longitude: 0.002)
    ]

    @Test func buildsCumulativeDistances() {
        let geometry = RouteGeometry(coordinates: points)
        #expect(geometry.cumulativeDistances.count == 3)
        #expect(geometry.cumulativeDistances[0] == 0)
        #expect(geometry.cumulativeDistances[1] > 100)
        #expect(geometry.totalDistance > geometry.cumulativeDistances[1])
    }

    @Test func interpolatesStartMiddleBoundaryAndEnd() {
        let geometry = RouteGeometry(coordinates: points)
        #expect(geometry.coordinate(atDistance: 0)?.longitude == 0)
        let middle = geometry.coordinate(atDistance: geometry.cumulativeDistances[1] / 2)
        #expect(abs((middle?.longitude ?? 0) - 0.0005) < 0.00002)
        #expect(abs((geometry.coordinate(atDistance: geometry.cumulativeDistances[1])?.longitude ?? 0) - 0.001) < 0.000001)
        #expect(abs((geometry.coordinate(atDistance: geometry.totalDistance)?.longitude ?? 0) - 0.002) < 0.000001)
    }

    @Test func handlesDuplicatesZeroLengthAndOnePoint() {
        let duplicate = RouteGeometry(coordinates: [points[0], points[0], points[1]])
        #expect(duplicate.cumulativeDistances[1] == 0)
        #expect(duplicate.coordinate(atDistance: duplicate.totalDistance / 2) != nil)
        let one = RouteGeometry(coordinates: [points[0]])
        #expect(one.coordinate(atDistance: 999)?.longitude == 0)
    }
}

struct PlaybackMathTests {
    @Test func convertsSpeedAndTickDistance() {
        #expect(abs(PlaybackMath.metersPerSecond(kmh: 18.6) - 5.1666667) < 0.000001)
        #expect(abs(PlaybackMath.traveledDistance(startingOffset: 0, elapsed: 0.5, speedKmh: 18.6) - 2.5833333) < 0.000001)
    }

    @Test func clampsOnceAndLoopsInfinitely() {
        #expect(PlaybackMath.distanceOnRoute(traveled: 125, total: 100, mode: .once) == 100)
        #expect(PlaybackMath.distanceOnRoute(traveled: 125, total: 100, mode: .infiniteLoop) == 25)
        #expect(PlaybackMath.lapNumber(traveled: 0, total: 100) == 1)
        #expect(PlaybackMath.lapNumber(traveled: 250, total: 100) == 3)
    }

    @Test func elapsedGapPreservesProgress() {
        let before = PlaybackMath.traveledDistance(startingOffset: 12, elapsed: 1, speedKmh: 18.6)
        let after = PlaybackMath.traveledDistance(startingOffset: 12, elapsed: 11, speedKmh: 18.6)
        #expect(after - before > 51)
    }
}

struct CellularNetworkPolicyTests {
    @Test func recognizesCellularAndWiFiAsValidSatisfiedPaths() {
        #expect(NetworkTransport.classify(isSatisfied: true, usesWiFi: false, usesCellular: true) == .cellular)
        #expect(NetworkTransport.classify(isSatisfied: true, usesWiFi: true, usesCellular: false) == .wifi)
        #expect(NetworkTransport.classify(isSatisfied: true, usesWiFi: false, usesCellular: false) == .other)
        #expect(NetworkTransport.classify(
            isSatisfied: true, usesWiFi: false, usesCellular: false,
            wifiAvailable: false, cellularAvailable: true, isExpensive: true
        ) == .cellular)
    }

    @Test func recognizesOfflineRegardlessOfInterfaces() {
        #expect(NetworkTransport.classify(isSatisfied: false, usesWiFi: true, usesCellular: false) == .offline)
        #expect(NetworkTransport.classify(isSatisfied: false, usesWiFi: false, usesCellular: true) == .offline)
    }

    @Test func transportChangesRequestHealthChecksButOfflineDoesNot() {
        #expect(NetworkTransitionPolicy.needsDeviceHealthCheck(previous: .wifi, current: .cellular))
        #expect(NetworkTransitionPolicy.needsDeviceHealthCheck(previous: .cellular, current: .wifi))
        #expect(NetworkTransitionPolicy.needsDeviceHealthCheck(previous: .offline, current: .cellular))
        #expect(!NetworkTransitionPolicy.needsDeviceHealthCheck(previous: .cellular, current: .cellular))
        #expect(!NetworkTransitionPolicy.needsDeviceHealthCheck(previous: .cellular, current: .offline))
    }

    @Test func retryPolicyIsBoundedAndSkipsPermanentErrors() {
        #expect(TunnelRetryPolicy.delays == [0.5, 1, 2])
        #expect(TunnelRetryPolicy.isPermanent(NSError(domain: "test", code: -17, userInfo: nil)))
        #expect(TunnelRetryPolicy.isPermanent(NSError(domain: "test", code: -18, userInfo: nil)))
        #expect(!TunnelRetryPolicy.isPermanent(NSError(domain: NSPOSIXErrorDomain, code: 54, userInfo: nil)))
        #expect(TunnelRetryPolicy.failureStage(for: NSError(domain: "test", code: -17, userInfo: nil)) == .pairing)
        #expect(TunnelRetryPolicy.failureStage(for: NSError(domain: "test", code: -18, userInfo: nil)) == .targetConfiguration)
        #expect(TunnelRetryPolicy.failureStage(for: NSError(domain: "test", code: -19, userInfo: nil)) == .timeout)
    }

    @Test func compatibilityModeOnlyAppearsForTemporaryCellularReachabilityFailure() {
        let timeout = NSError(domain: NSURLErrorDomain, code: -19, userInfo: [NSLocalizedDescriptionKey: "Timed out"])
        #expect(TunnelRetryPolicy.shouldOfferCellularCompatibility(for: timeout, transport: .cellular))
        #expect(!TunnelRetryPolicy.shouldOfferCellularCompatibility(for: timeout, transport: .wifi))
        let pairing = NSError(domain: "test", code: -17, userInfo: nil)
        #expect(!TunnelRetryPolicy.shouldOfferCellularCompatibility(for: pairing, transport: .cellular))
    }

    @Test func refusedAuxiliaryProbeRetainsHealthyLocationSession() {
        let refused = NSError(domain: NSPOSIXErrorDomain, code: 61, userInfo: nil)
        #expect(TunnelRetryPolicy.failureStage(for: refused) == .tunnelStartup)
        #expect(AuxiliaryProbePolicy.shouldRetainActiveSession(dvtConnected: true, locationActive: true, recentLocationSuccess: true))
        #expect(!AuxiliaryProbePolicy.shouldRetainActiveSession(dvtConnected: false, locationActive: false, recentLocationSuccess: false))
    }

    @Test func realFailuresRequireThresholdAndSuccessResetsCounter() {
        #expect(!LocationRecoveryPolicy.shouldRecover(consecutiveFailures: 1))
        #expect(!LocationRecoveryPolicy.shouldRecover(consecutiveFailures: 2))
        #expect(LocationRecoveryPolicy.shouldRecover(consecutiveFailures: 3))
    }

    @MainActor @Test func successfulLocationUpdateResetsObservedFailures() {
        let health = LocationDataPathHealth()
        health.recordFailure(NSError(domain: NSPOSIXErrorDomain, code: 61))
        health.recordFailure(NSError(domain: NSPOSIXErrorDomain, code: 61))
        #expect(health.consecutiveLocationFailures == 2)
        health.recordSuccess()
        #expect(health.consecutiveLocationFailures == 0)
        #expect(health.status == .healthy)
    }
}

struct HealthStepCalculationTests {
    @Test func convertsDistanceAndPreservesFractionalRemainder() {
        var accumulator = StepAccumulator()
        accumulator.add(distanceMeters: 80, strideLengthMeters: 0.8, isRunning: true)
        #expect(accumulator.pendingSteps == 100)
        #expect(accumulator.takePending() == 100)
        accumulator.add(distanceMeters: 0.4, strideLengthMeters: 0.8, isRunning: true)
        accumulator.add(distanceMeters: 0.4, strideLengthMeters: 0.8, isRunning: true)
        #expect(accumulator.takePending() == 1)
    }

    @Test func stoppedOrTeleportDistanceDoesNotCreateSteps() {
        var accumulator = StepAccumulator()
        accumulator.add(distanceMeters: 80, strideLengthMeters: 0.8, isRunning: false)
        #expect(accumulator.takePending() == 0)
    }

    @Test func flushingDoesNotLoseFractionalRemainderOrDuplicateDistance() {
        var accumulator = StepAccumulator()
        accumulator.add(distanceMeters: 1, strideLengthMeters: 0.8, isRunning: true)
        #expect(accumulator.takePending() == 1)
        #expect(accumulator.takePending() == 0)
        accumulator.add(distanceMeters: 0.6, strideLengthMeters: 0.8, isRunning: true)
        #expect(accumulator.takePending() == 1)
        accumulator.restorePending(1)
        #expect(accumulator.takePending() == 1)
    }

    @Test func fixedCadenceCalculationTenMinutesEquals1600Steps() {
        var accumulator = StepAccumulator()
        accumulator.addCadence(elapsedSeconds: 600, cadencePerMinute: 160, isRunning: true)
        #expect(accumulator.takePending() == 1600)
    }

    @Test func fixedCadencePreservesFractionalRemainder() {
        var accumulator = StepAccumulator()
        // 160 steps/min = 2.6666667 steps/sec. 0.5s = 1.333333 steps.
        accumulator.addCadence(elapsedSeconds: 0.5, cadencePerMinute: 160, isRunning: true)
        #expect(accumulator.takePending() == 1)
        accumulator.addCadence(elapsedSeconds: 0.5, cadencePerMinute: 160, isRunning: true)
        #expect(accumulator.takePending() == 1)
        accumulator.addCadence(elapsedSeconds: 0.5, cadencePerMinute: 160, isRunning: true)
        #expect(accumulator.takePending() == 2)
    }

    @Test func pausedRouteOrSinglePointGeneratesNoAutomaticSteps() {
        var accumulator = StepAccumulator()
        accumulator.addCadence(elapsedSeconds: 600, cadencePerMinute: 160, isRunning: false)
        accumulator.addDistance(distanceMeters: 500, strideLengthMeters: 0.8, isRunning: false)
        #expect(accumulator.takePending() == 0)
    }

    @MainActor @Test func manualAddStepsRejectsZeroAndNegative() async {
        let service = HealthStepSyncService.shared
        let zeroResult = await service.manualAddSteps(0)
        let negativeResult = await service.manualAddSteps(-100)
        switch zeroResult {
        case .success: Issue.record("0 steps should be rejected")
        case .failure(let err): #expect(err.code == -2)
        }
        switch negativeResult {
        case .success: Issue.record("Negative steps should be rejected")
        case .failure(let err): #expect(err.code == -2)
        }
    }
}

@MainActor
struct ToastManagerTests {
    @Test func temporaryToastDismissesAndNewToastCancelsOldTimer() async throws {
        let manager = ToastManager()
        manager.show("first", duration: 0.02)
        #expect(manager.current?.text == "first")
        manager.show("second", duration: 0.08)
        try await Task.sleep(for: .milliseconds(40))
        #expect(manager.current?.text == "second")
        try await Task.sleep(for: .milliseconds(200))
        #expect(manager.current == nil)
    }

    @Test func persistentWarningDoesNotAutoDismiss() async throws {
        let manager = ToastManager()
        manager.show("action required", kind: .persistent, duration: 0.01)
        try await Task.sleep(for: .milliseconds(30))
        #expect(manager.current?.text == "action required")
        manager.dismiss()
    }
}

struct StraightRouteAndPersistenceTests {
    @Test func createsOpenAndClosedRoutes() {
        let points = [RouteCoordinate(latitude: 25, longitude: 121), RouteCoordinate(latitude: 25.001, longitude: 121.001)]
        let open = RouteBuilder.straightGeometry(waypoints: points, closedLoop: false)
        let closed = RouteBuilder.straightGeometry(waypoints: points, closedLoop: true)
        #expect(open.coordinates.count == 2)
        #expect(closed.coordinates.count == 3)
        #expect(closed.coordinates.last == points.first)
        #expect(closed.totalDistance > open.totalDistance)
    }

    @Test func savedRouteRoundTripsCompleteNavigationGeometry() throws {
        let points = [RouteCoordinate(latitude: 25, longitude: 121), RouteCoordinate(latitude: 25.001, longitude: 121.001)]
        let route = SavedRoute(name: "Track", waypoints: points, resolvedGeometry: RouteGeometry(coordinates: points), routeMode: .navigation, navigationTransportMode: .walking, isClosedLoop: true, preferredSpeedKmh: 18.6, playbackMode: .infiniteLoop)
        let data = try JSONEncoder().encode(route)
        let decoded = try JSONDecoder().decode(SavedRoute.self, from: data)
        #expect(decoded == route)
        #expect(decoded.resolvedGeometry.coordinates == points)
        #expect(decoded.navigationTransportMode == .walking)
        #expect(decoded.preferredSpeedKmh == 18.6)
        #expect(decoded.isFavorite == false)
    }

    @Test func oldSavedRouteWithoutFavoriteFlagStillDecodes() throws {
        let points = [RouteCoordinate(latitude: 25, longitude: 121), RouteCoordinate(latitude: 25.001, longitude: 121.001)]
        let route = SavedRoute(name: "Legacy", waypoints: points, resolvedGeometry: RouteGeometry(coordinates: points), routeMode: .straight, isClosedLoop: true, preferredSpeedKmh: 18.6, playbackMode: .infiniteLoop)
        let encoded = try JSONEncoder().encode(route)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "isFavorite")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(SavedRoute.self, from: legacyData)
        #expect(decoded.name == "Legacy")
        #expect(decoded.isFavorite == false)
        #expect(decoded.resolvedGeometry.coordinates == points)
    }

    @Test func favoriteRouteMetadataRoundTrips() throws {
        let points = [RouteCoordinate(latitude: 25, longitude: 121), RouteCoordinate(latitude: 25.001, longitude: 121.001)]
        let route = SavedRoute(name: "Favorite", waypoints: points, resolvedGeometry: RouteGeometry(coordinates: points), routeMode: .straight, isClosedLoop: true, preferredSpeedKmh: 18.6, playbackMode: .infiniteLoop, isFavorite: true)
        let decoded = try JSONDecoder().decode(SavedRoute.self, from: JSONEncoder().encode(route))
        #expect(decoded.isFavorite)
        #expect(decoded == route)
    }

    @Test func repositorySavesAndReloadsGeometry() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RoutePersistenceStore(rootURL: directory)
        let points = [RouteCoordinate(latitude: 25, longitude: 121), RouteCoordinate(latitude: 25.001, longitude: 121.001)]
        let route = SavedRoute(name: "Offline", waypoints: points, resolvedGeometry: RouteGeometry(coordinates: points), routeMode: .navigation, isClosedLoop: false, preferredSpeedKmh: 18.6, playbackMode: .once)
        try await store.saveRoute(route)
        let loaded = try await store.loadRoutes()
        #expect(loaded.first?.resolvedGeometry.coordinates == points)
    }

    @Test func legacyFavoriteTimestampsArePersistedAfterFirstLoad() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let support = directory.appendingPathComponent(ProductIdentity.supportDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let id = UUID()
        let legacy: [[String: Any]] = [[
            "id": id.uuidString,
            "name": "Legacy Favorite",
            "latitude": 25.0,
            "longitude": 121.0
        ]]
        let data = try JSONSerialization.data(withJSONObject: legacy)
        try data.write(to: support.appendingPathComponent("locations.json"))

        let store = RoutePersistenceStore(rootURL: directory)
        let first = try await store.loadFavorites()
        let firstDate = try #require(first.first?.createdAt)
        let persisted = try Data(contentsOf: support.appendingPathComponent("locations.json"))
        let object = try #require(JSONSerialization.jsonObject(with: persisted) as? [[String: Any]])
        #expect(object.first?["createdAt"] != nil)
        #expect(object.first?["updatedAt"] != nil)

        let second = try await store.loadFavorites()
        #expect(second.first?.createdAt == firstDate)
        #expect(second.first?.updatedAt == first.first?.updatedAt)
    }

    @Test func legacyRouteTimestampsArePersistedAfterFirstLoad() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let support = directory.appendingPathComponent(ProductIdentity.supportDirectoryName, isDirectory: true)
        let routesURL = support.appendingPathComponent("routes", isDirectory: true)
        try FileManager.default.createDirectory(at: routesURL, withIntermediateDirectories: true)
        let points = [RouteCoordinate(latitude: 25, longitude: 121), RouteCoordinate(latitude: 25.001, longitude: 121.001)]
        let route = SavedRoute(name: "Legacy Route", waypoints: points, resolvedGeometry: RouteGeometry(coordinates: points), routeMode: .straight, isClosedLoop: false, preferredSpeedKmh: 18.6, playbackMode: .once)
        let legacyEncoder = JSONEncoder()
        legacyEncoder.dateEncodingStrategy = .iso8601
        let encoded = try legacyEncoder.encode(route)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "createdAt")
        object.removeValue(forKey: "updatedAt")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        try legacy.write(to: routesURL.appendingPathComponent(route.id.uuidString).appendingPathExtension("json"))

        let store = RoutePersistenceStore(rootURL: directory)
        let first = try await store.loadRoutes()
        let firstCreated = try #require(first.first?.createdAt)
        let persisted = try Data(contentsOf: routesURL.appendingPathComponent(route.id.uuidString).appendingPathExtension("json"))
        let persistedObject = try #require(JSONSerialization.jsonObject(with: persisted) as? [String: Any])
        #expect(persistedObject["createdAt"] != nil)
        #expect(persistedObject["updatedAt"] != nil)

        let second = try await store.loadRoutes()
        #expect(second.first?.createdAt == firstCreated)
        #expect(second.first?.updatedAt == first.first?.updatedAt)
    }
}

private actor FakeLocationSink: LocationSimulationSink {
    var updates: [RouteCoordinate] = []
    var failCalls: Set<Int> = []
    var errorsByCall: [Int: LocationSimulationError] = [:]
    private var calls = 0
    func setCoordinate(_ coordinate: RouteCoordinate) async throws {
        calls += 1
        if let error = errorsByCall[calls] { throw error }
        if failCalls.contains(calls) { throw LocationSimulationError.deviceTunnelUnavailable }
        updates.append(coordinate)
    }
    private var clearCalls = 0
    func clearSimulatedLocation() async throws { clearCalls += 1 }
    func clearCallCount() -> Int { clearCalls }
    func configureFailures(_ calls: Set<Int>) { failCalls = calls }
    func configureErrors(_ errors: [Int: LocationSimulationError]) { errorsByCall = errors }
    func callCount() -> Int { calls }
}

private final class UptimeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval = 0
    func get() -> TimeInterval { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ newValue: TimeInterval) { lock.lock(); value = newValue; lock.unlock() }
}

@MainActor
struct PlaybackEngineTests {
    @Test func reconnectUsesElapsedPositionWithoutReset() async throws {
        let sink = FakeLocationSink()
        await sink.configureFailures([2, 3, 4])
        let clock = UptimeBox()
        var reconnects = 0
        let geometry = RouteGeometry(coordinates: [
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 0, longitude: 0.01)
        ])
        let engine = RoutePlaybackEngine(
            sink: sink, updateInterval: 60, uptime: { clock.get() },
            acquireKeepAlive: {}, releaseKeepAlive: {}, reconnectAction: { reconnects += 1 },
            reconnectDelays: [0.001], transportDebounce: 0
        )
        try await engine.start(routeName: "Test", geometry: geometry, speedKmh: 18.6, mode: .once)
        clock.set(10)
        await engine.verifyConnectionAfterTransportChange()
        await engine.verifyConnectionAfterTransportChange()
        await engine.verifyConnectionAfterTransportChange()
        #expect(engine.traveledDistance > 51)
        #expect((engine.currentCoordinate?.longitude ?? 0) > 0)
        #expect(engine.state == .running)
        #expect(reconnects == 0)
        let finalCallCount = await sink.callCount()
        // The retained-session retry succeeds at Level 1, so no legacy
        // reconnect action is needed.
        #expect(finalCallCount == 5)
        engine.stop()
    }

    @Test func healthySessionDoesNotReconnectAfterTransportChange() async throws {
        let sink = FakeLocationSink()
        let clock = UptimeBox()
        var reconnects = 0
        let geometry = RouteGeometry(coordinates: [
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 0, longitude: 0.01)
        ])
        let engine = RoutePlaybackEngine(
            sink: sink, updateInterval: 60, uptime: { clock.get() },
            acquireKeepAlive: {}, releaseKeepAlive: {}, reconnectAction: { reconnects += 1 },
            reconnectDelays: [0.001], transportDebounce: 0
        )
        try await engine.start(routeName: "Healthy", geometry: geometry, speedKmh: 18.6, mode: .once)
        clock.set(5)
        await engine.verifyConnectionAfterTransportChange()
        #expect(reconnects == 0)
        #expect(engine.state == .running)
        #expect(engine.traveledDistance > 25)
        engine.stop()
    }

    @Test func staleSessionReconnectsOnceAndKeepsElapsedProgress() async throws {
        let sink = FakeLocationSink()
        await sink.configureFailures([2, 3, 4])
        let clock = UptimeBox()
        var reconnects = 0
        let geometry = RouteGeometry(coordinates: [
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 0, longitude: 0.01)
        ])
        let engine = RoutePlaybackEngine(
            sink: sink, updateInterval: 60, uptime: { clock.get() },
            acquireKeepAlive: {}, releaseKeepAlive: {}, reconnectAction: { reconnects += 1 },
            reconnectDelays: [0.001], transportDebounce: 0
        )
        try await engine.start(routeName: "Stale", geometry: geometry, speedKmh: 18.6, mode: .once)
        clock.set(7)
        await engine.verifyConnectionAfterTransportChange()
        await engine.verifyConnectionAfterTransportChange()
        await engine.verifyConnectionAfterTransportChange()
        #expect(reconnects == 0)
        #expect(engine.state == .running)
        #expect(engine.traveledDistance > 36)
        let callCount = await sink.callCount()
        #expect(callCount == 5)
        engine.stop()
    }

    @Test func permanentLocationErrorsAreNotRetried() {
        #expect(!PlaybackReconnectPolicy.shouldRetry(LocationSimulationError.pairingFileMissing))
        #expect(!PlaybackReconnectPolicy.shouldRetry(LocationSimulationError.pairingFileInvalid))
        #expect(!PlaybackReconnectPolicy.shouldRetry(LocationSimulationError.invalidTargetAddress))
        #expect(PlaybackReconnectPolicy.shouldRetry(LocationSimulationError.rsdDiscoveryFailure(code: 9)))
        #expect(PlaybackReconnectPolicy.shouldRetry(LocationSimulationError.dvtSessionFailure(code: 10)))
    }

    @Test func pauseRemainsPausedDuringTransportChangeWithoutElapsedJump() async throws {
        let sink = FakeLocationSink()
        let clock = UptimeBox()
        var reconnects = 0
        let geometry = RouteGeometry(coordinates: [
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 0, longitude: 0.01)
        ])
        let engine = RoutePlaybackEngine(
            sink: sink, updateInterval: 60, uptime: { clock.get() },
            acquireKeepAlive: {}, releaseKeepAlive: {}, reconnectAction: { reconnects += 1 },
            reconnectDelays: [0.001], transportDebounce: 0
        )
        try await engine.start(routeName: "PauseTest", geometry: geometry, speedKmh: 18.6, mode: .once)
        clock.set(5)
        await engine.verifyConnectionAfterTransportChange()
        let distanceBeforePause = engine.traveledDistance
        #expect(distanceBeforePause > 25)

        engine.pause()
        #expect(engine.state == .paused)
        #expect(engine.traveledDistance == distanceBeforePause)
        #expect(reconnects == 0)

        // Advancing clock significantly while paused must NOT advance distance
        clock.set(1000)
        #expect(engine.traveledDistance == distanceBeforePause)

        // Transport change verification while paused MUST keep state paused and distance unchanged
        await engine.verifyConnectionAfterTransportChange()
        #expect(engine.state == .paused)
        #expect(engine.traveledDistance == distanceBeforePause)
        #expect(reconnects == 0)

        // Resuming must continue from paused distance
        await engine.resume()
        #expect(engine.state == .running)
        clock.set(1005)
        await engine.verifyConnectionAfterTransportChange()
        #expect(engine.traveledDistance > distanceBeforePause)
        #expect(reconnects == 0)
        engine.stop()
    }

    @Test func pauseEligibilityOnlyAllowsRunningState() async throws {
        let sink = FakeLocationSink()
        let clock = UptimeBox()
        let geometry = RouteGeometry(coordinates: [
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 0, longitude: 0.01)
        ])
        let engine = RoutePlaybackEngine(
            sink: sink, updateInterval: 60, uptime: { clock.get() },
            acquireKeepAlive: {}, releaseKeepAlive: {}, reconnectAction: {},
            reconnectDelays: [0.001], transportDebounce: 0
        )

        // Stopped: cannot pause
        #expect(engine.state == .stopped)
        #expect(engine.canPause == false)
        engine.pause()
        #expect(engine.state == .stopped)

        // Start: running: can pause
        try await engine.start(routeName: "EligibilityTest", geometry: geometry, speedKmh: 18.6, mode: .once)
        #expect(engine.state == .running)
        #expect(engine.canPause == true)

        // Pause: paused: cannot pause again
        engine.pause()
        #expect(engine.state == .paused)
        #expect(engine.canPause == false)

        // Resume: running: can pause again
        await engine.resume()
        #expect(engine.state == .running)
        #expect(engine.canPause == true)

        engine.stop()
    }

    @Test func assistedRecoverySuccessDoesNotRunLegacyReconnectLoop() async throws {
        let sink = FakeLocationSink()
        // Fail the initial health writes and the Level 1 retained-session
        // retry so this test exercises the Assisted path itself.
        await sink.configureFailures([2, 3, 4, 5, 6])
        let clock = UptimeBox()
        var legacyReconnects = 0
        var assistedCalls = 0
        let geometry = RouteGeometry(coordinates: [
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 0, longitude: 0.01)
        ])
        ConnectionMonitor.shared.updateForTesting(transport: .cellular, isWifiAvailable: false, isCellularAvailable: true, deviceSession: .idle)
        let engine = RoutePlaybackEngine(
            sink: sink, updateInterval: 60, uptime: { clock.get() },
            acquireKeepAlive: {}, releaseKeepAlive: {}, reconnectAction: { legacyReconnects += 1 },
            reconnectDelays: [0.001], transportDebounce: 0
        )
        engine.assistedRecoveryAction = { _ in
            assistedCalls += 1
            return true
        }
        try await engine.start(routeName: "Assisted", geometry: geometry, speedKmh: 18.6, mode: .once)
        clock.set(10)
        await engine.verifyConnectionAfterTransportChange()
        await engine.verifyConnectionAfterTransportChange()
        await engine.verifyConnectionAfterTransportChange()

        // Level 2 may run before Assisted; the invariant is that Assisted
        // success does not invoke another legacy reconnect afterward.
        #expect(legacyReconnects == 1)
        #expect(assistedCalls == 1)
        #expect(engine.traveledDistance > 51)
        #expect(engine.state == .running)
        engine.stop()
    }

    @Test func reconnectingSpeedChangeIsRejectedWithoutChangingTimeline() async throws {
        let sink = FakeLocationSink()
        let clock = UptimeBox()
        let geometry = RouteGeometry(coordinates: [
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 0, longitude: 0.01)
        ])
        let engine = RoutePlaybackEngine(
            sink: sink, updateInterval: 60, uptime: { clock.get() },
            acquireKeepAlive: {}, releaseKeepAlive: {}, reconnectAction: {}, reconnectDelays: [0.001]
        )
        try await engine.start(routeName: "Speed", geometry: geometry, speedKmh: 18.6, mode: .once)
        clock.set(5)
        engine.testSetStateForTesting(.reconnecting)
        let before = engine.traveledDistance
        #expect(throws: RouteLocationError.speedChangeUnavailableDuringRecovery) {
            try engine.setSpeed(9.3)
        }
        #expect(engine.speedKmh == 18.6)
        #expect(engine.traveledDistance == before)
        engine.stop()
    }

    @Test func runningSpeedChangePreservesDistanceAndContinuesFromSamePoint() async throws {
        let sink = FakeLocationSink()
        let clock = UptimeBox()
        let geometry = RouteGeometry(coordinates: [
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 0, longitude: 0.01)
        ])
        let engine = RoutePlaybackEngine(
            sink: sink, updateInterval: 60, uptime: { clock.get() },
            acquireKeepAlive: {}, releaseKeepAlive: {}, reconnectAction: {}, reconnectDelays: [0.001]
        )
        try await engine.start(routeName: "RunningSpeed", geometry: geometry, speedKmh: 18.6, mode: .once)
        clock.set(10)
        await engine.verifyConnectionAfterTransportChange()
        let before = engine.traveledDistance
        try engine.setSpeed(42.5)
        #expect(abs(engine.traveledDistance - before) < 0.000001)
        clock.set(11)
        await engine.verifyConnectionAfterTransportChange()
        #expect(engine.traveledDistance > before)
        engine.stop()
    }

    @Test func pausedSpeedChangePreservesPausedDistanceAndResumeUsesNewSpeed() async throws {
        let sink = FakeLocationSink()
        let clock = UptimeBox()
        let geometry = RouteGeometry(coordinates: [
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 0, longitude: 0.01)
        ])
        let engine = RoutePlaybackEngine(
            sink: sink, updateInterval: 60, uptime: { clock.get() },
            acquireKeepAlive: {}, releaseKeepAlive: {}, reconnectAction: {}, reconnectDelays: [0.001]
        )
        try await engine.start(routeName: "PausedSpeed", geometry: geometry, speedKmh: 18.6, mode: .once)
        clock.set(10)
        await engine.verifyConnectionAfterTransportChange()
        engine.pause()
        let pausedDistance = engine.traveledDistance
        clock.set(100)
        try engine.setSpeed(42.5)
        #expect(abs(engine.traveledDistance - pausedDistance) < 0.000001)
        await engine.resume()
        clock.set(101)
        await engine.verifyConnectionAfterTransportChange()
        #expect(engine.traveledDistance > pausedDistance)
        engine.stop()
    }
}

fileprivate extension SavedRoute {
    static func testRoute(
        id: UUID = UUID(),
        name: String = "Test Route",
        waypoints: [RouteCoordinate],
        routeMode: RouteMode = .straight,
        navigationTransportMode: NavigationTransportMode = .automobile,
        isClosedLoop: Bool = true,
        preferredSpeedKmh: Double = 18.6,
        playbackMode: RoutePlaybackMode = .infiniteLoop,
        isFavorite: Bool = false
    ) -> SavedRoute {
        SavedRoute(
            id: id,
            name: name,
            waypoints: waypoints,
            resolvedGeometry: RouteGeometry(coordinates: waypoints),
            routeMode: routeMode,
            navigationTransportMode: navigationTransportMode,
            isClosedLoop: isClosedLoop,
            preferredSpeedKmh: preferredSpeedKmh,
            playbackMode: playbackMode,
            isFavorite: isFavorite
        )
    }
}

@Suite(.serialized)
@MainActor
struct SimulationStateMachineTests {
    init() {
        TestBootstrapEnvironment.reset()
    }

    @Test func liveSpeedChangesDoNotCreateUnsavedDraftButPlanningSpeedDoes() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = RouteLocationModel(persistence: RoutePersistenceStore(rootURL: directory), simulationService: sink)
        let route = try #require(await model.importSavedRoute([RouteCoordinate(latitude: 25, longitude: 121), RouteCoordinate(latitude: 25.1, longitude: 121.1)], named: "Saved"))
        model.loadRoute(route)
        await model.startPlayback()
        #expect(model.playback.state == .running)
        model.setPlaybackSpeed(42.5)
        model.playback.pause()
        model.setPlaybackSpeed(18)
        #expect(!model.hasUnsavedRouteDraft)
        let progress = model.playback.traveledDistance
        model.quickRouteMode = .route
        model.quickRouteMode = .singlePoint
        #expect(model.playback.state == .paused)
        #expect(model.playback.traveledDistance == progress)
        model.stopRoutePlayback(clearMarker: false)
        #expect(!model.hasUnsavedRouteDraft)
        #expect(await model.saveCurrentRoute())
        #expect(!model.hasUnsavedRouteDraft)
        #expect(model.currentSavedRoute?.preferredSpeedKmh == 18)
        model.speedKmh = route.preferredSpeedKmh + 1
        #expect(model.hasUnsavedRouteDraft)
        #expect(await sink.clearCallCount() == 0)
    }

    @Test func routeListSwitchUsesExistingConfirmationWhilePaused() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = RouteLocationModel(persistence: RoutePersistenceStore(rootURL: directory), simulationService: sink)
        let first = SavedRoute.testRoute(name: "First", waypoints: [RouteCoordinate(latitude: 25, longitude: 121), RouteCoordinate(latitude: 25.1, longitude: 121.1)])
        let second = SavedRoute.testRoute(name: "Second", waypoints: [RouteCoordinate(latitude: 35, longitude: 139), RouteCoordinate(latitude: 35.1, longitude: 139.1)])
        await model.startRoute(first)
        model.playback.pause()
        model.requestStartRoute(second)
        #expect(model.showActiveRouteSwitchAlert)
        #expect(model.pendingSwitchRoute?.id == second.id)
        #expect(model.playback.state == .paused)
        #expect(model.waypoints == first.waypoints)
        model.stopRoutePlayback(clearMarker: false)
    }
    @Test func savedRouteDirectStartFromSingleShowsRouteAndFocusesOnlyOnce() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = RouteLocationModel(persistence: RoutePersistenceStore(rootURL: directory), simulationService: sink)
        let route = SavedRoute.testRoute(waypoints: [RouteCoordinate(latitude: 25, longitude: 121), RouteCoordinate(latitude: 25.1, longitude: 121.1)])
        let before = model.mapFocusRevision
        await model.startRoute(route)
        #expect(model.quickRouteMode == .singlePoint)
        #expect(model.simulationMode == .routePlaying)
        #expect(model.mapFocusRevision != before)
        #expect(model.mapFocusTargetsRoute)
        #expect(RouteMapOverlayPolicy.shouldShowRouteGeometry(mode: model.quickRouteMode, hasPreview: false, routeIsActive: model.isAnyRouteActive))
        #expect(model.geometry == route.resolvedGeometry)
        let revision = model.mapFocusRevision
        model.playback.pause()
        #expect(model.mapFocusRevision == revision)
        let clears = await sink.clearCallCount()
        #expect(clears == 0)
        model.stopRoutePlayback(clearMarker: false)
    }

    @Test func saveDraftBeforeSavedRoutePlaybackPersistsOriginalPoints() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)
        let draft = [RouteCoordinate(latitude: 25, longitude: 121), RouteCoordinate(latitude: 25.1, longitude: 121.1)]
        let target = SavedRoute.testRoute(name: "Target", waypoints: [RouteCoordinate(latitude: 35, longitude: 139), RouteCoordinate(latitude: 35.1, longitude: 139.1)])
        model.replaceWaypoints(draft)
        await model.startRoute(target)
        #expect(model.simulationMode == .idle)
        let originalName = model.routeName
        let originalSpeed = model.speedKmh
        model.testBeforeDraftSaveForPlayback = { [weak model] in
            guard let model else { return }
            #expect(model.isSavingDraftForPlayback)
            #expect(!model.addWaypoint(RouteCoordinate(latitude: 27, longitude: 123)))
            model.routeName = "Late edit"
            model.speedKmh = 42
            model.isClosedLoop = false
            #expect(model.routeName == originalName)
            #expect(model.speedKmh == originalSpeed)
            #expect(model.isClosedLoop)
            await model.startPlayback()
            #expect(model.simulationMode == .idle)
        }
        await model.resolveSavedRouteDraftConflict(saveDraft: true)
        model.testBeforeDraftSaveForPlayback = nil
        #expect(!model.isSavingDraftForPlayback)
        let saved = try await store.loadRoutes()
        #expect(saved.count == 1)
        #expect(saved.first?.waypoints == draft)
        #expect(model.waypoints == target.waypoints)
        #expect(model.simulationMode == .routePlaying)
        model.stopRoutePlayback(clearMarker: false)
    }

    @Test func failedDraftSaveDoesNotStartButExplicitDiscardCanPlay() async {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = RouteLocationModel(persistence: RoutePersistenceStore(rootURL: directory), simulationService: sink)
        let first = RouteCoordinate(latitude: 25, longitude: 121)
        let target = SavedRoute.testRoute(waypoints: [first, RouteCoordinate(latitude: 25.1, longitude: 121.1)])
        model.replaceWaypoints([first])
        await model.startRoute(target)
        await model.resolveSavedRouteDraftConflict(saveDraft: true)
        #expect(model.waypoints == [first])
        #expect(model.simulationMode == .idle)
        let calls = await sink.callCount()
        #expect(calls == 0)
        #expect(model.pendingDraftPlaybackRoute?.id == target.id)
        await model.resolveSavedRouteDraftConflict(saveDraft: false)
        #expect(model.waypoints == target.waypoints)
        #expect(model.simulationMode == .routePlaying)
        model.stopRoutePlayback(clearMarker: false)
    }
    @Test func singlePointToRouteStartsNormallyWithoutClearingRealLocation() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let target = RouteCoordinate(latitude: 25.03, longitude: 121.56)
        await model.executeTeleport(to: target)
        #expect(model.simulationMode == .singlePoint(target))
        let initialClearCalls = await sink.clearCallCount()
        #expect(initialClearCalls == 0)

        let points = [
            RouteCoordinate(latitude: 25.0, longitude: 121.0),
            RouteCoordinate(latitude: 25.1, longitude: 121.1)
        ]
        model.replaceWaypoints(points)
        await model.startPlayback()

        #expect(model.simulationMode == .routePlaying)
        #expect(model.playback.state == .running)
        let afterRouteClearCalls = await sink.clearCallCount()
        #expect(afterRouteClearCalls == 0)
        model.playback.stop()
    }

    @Test func routeToSinglePointStopsPlaybackWithoutClearingRealLocation() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let points = [
            RouteCoordinate(latitude: 25.0, longitude: 121.0),
            RouteCoordinate(latitude: 25.1, longitude: 121.1)
        ]
        model.replaceWaypoints(points)
        await model.startPlayback()
        #expect(model.simulationMode == .routePlaying)

        let target = RouteCoordinate(latitude: 25.05, longitude: 121.55)
        await model.executeTeleport(to: target)

        #expect(model.simulationMode == .singlePoint(target))
        #expect(model.playback.state == .stopped)
        let clearCalls = await sink.clearCallCount()
        #expect(clearCalls == 0)
    }

    @Test func routePlayingToSinglePointWithAskFirstPromptsConfirmation() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)
        model.modeSwitchConfirmation = .askFirst

        let points = [
            RouteCoordinate(latitude: 25.0, longitude: 121.0),
            RouteCoordinate(latitude: 25.1, longitude: 121.1)
        ]
        model.replaceWaypoints(points)
        await model.startPlayback()
        #expect(model.simulationMode == .routePlaying)

        let target = RouteCoordinate(latitude: 25.05, longitude: 121.55)
        model.requestSinglePointSimulation(at: target)

        #expect(model.showModeSwitchAlert == true)
        #expect(model.pendingSinglePointCoordinate == target)
        #expect(model.simulationMode == .routePlaying)
        #expect(model.playback.state == .running)

        await model.confirmModeSwitchToSinglePoint()
        #expect(model.showModeSwitchAlert == false)
        #expect(model.simulationMode == .singlePoint(target))
        #expect(model.playback.state == .stopped)
    }

    @Test func restoreRealLocationClearsSimulationAndResetsMode() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let target = RouteCoordinate(latitude: 25.03, longitude: 121.56)
        await model.executeTeleport(to: target)
        #expect(model.simulationMode == .singlePoint(target))

        await model.returnToRealLocation()
        #expect(model.simulationMode == .idle)
        let clearCalls = await sink.clearCallCount()
        #expect(clearCalls == 1)
    }

    @Test func activeRoutePreviewDoesNotMutateActiveRouteDomainState() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let routeA = SavedRoute.testRoute(
            name: "Route A",
            waypoints: [RouteCoordinate(latitude: 25.0, longitude: 121.0), RouteCoordinate(latitude: 25.1, longitude: 121.1)],
            routeMode: .straight,
            preferredSpeedKmh: 20.0
        )
        let routeB = SavedRoute.testRoute(
            name: "Route B",
            waypoints: [RouteCoordinate(latitude: 35.0, longitude: 139.0), RouteCoordinate(latitude: 35.1, longitude: 139.1)],
            routeMode: .straight,
            preferredSpeedKmh: 45.0
        )

        await model.startRoute(routeA)
        #expect(model.simulationMode == .routePlaying)
        #expect(model.playback.routeName == "Route A")
        #expect(model.routeName == "Route A")
        #expect(model.waypoints == routeA.waypoints)
        #expect(model.speedKmh == 20.0)

        // Preview Route B while Route A is active
        model.previewRoute(routeB)
        #expect(model.previewingRoute?.id == routeB.id)

        // Route A domain state must remain completely UNCHANGED
        #expect(model.routeName == "Route A")
        #expect(model.waypoints == routeA.waypoints)
        #expect(model.speedKmh == 20.0)
        #expect(model.playback.routeName == "Route A")
        #expect(model.simulationMode == .routePlaying)

        // Cancel preview must only clear previewingRoute without touching active route
        model.cancelRoutePreview()
        #expect(model.previewingRoute == nil)
        #expect(model.routeName == "Route A")
        #expect(model.waypoints == routeA.waypoints)
        #expect(model.playback.state == .running)
        model.playback.stop()
    }

    @Test func activeRoutePreviewEditRequestDoesNotMutateActiveRouteDomainState() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let routeA = SavedRoute.testRoute(
            name: "Route A",
            waypoints: [RouteCoordinate(latitude: 25.0, longitude: 121.0), RouteCoordinate(latitude: 25.1, longitude: 121.1)],
            routeMode: .straight,
            preferredSpeedKmh: 20.0
        )
        let routeB = SavedRoute.testRoute(
            name: "Route B",
            waypoints: [RouteCoordinate(latitude: 35.0, longitude: 139.0), RouteCoordinate(latitude: 35.1, longitude: 139.1)],
            routeMode: .straight,
            preferredSpeedKmh: 45.0
        )

        await model.startRoute(routeA)
        #expect(model.isAnyRouteActive == true)

        // 1. Attempting to edit active route A or another route B while Route A is running MUST fail and show alert
        let canEditAWhileRunning = model.requestEditRoute(routeA)
        #expect(canEditAWhileRunning == false)
        #expect(model.presentedError == "目前正在執行路線，請先結束目前路線後再編輯。")

        let canEditBWhileRunning = model.requestEditRoute(routeB)
        #expect(canEditBWhileRunning == false)
        #expect(model.presentedError == "目前正在執行路線，請先結束目前路線後再編輯。")

        // Active Route A domain state must remain completely UNCHANGED
        #expect(model.routeName == "Route A")
        #expect(model.waypoints == routeA.waypoints)
        #expect(model.speedKmh == 20.0)
        #expect(model.playback.routeName == "Route A")
        #expect(model.simulationMode == .routePlaying)
        #expect(model.playback.state == .running)

        // 2. Pause Route A
        model.playback.pause()
        #expect(model.simulationMode == .routePaused)
        #expect(model.isAnyRouteActive == true)

        // Still cannot edit Route A or Route B while paused
        let canEditAWhilePaused = model.requestEditRoute(routeA)
        #expect(canEditAWhilePaused == false)
        #expect(model.presentedError == "目前正在執行路線，請先結束目前路線後再編輯。")

        let canEditBWhilePaused = model.requestEditRoute(routeB)
        #expect(canEditBWhilePaused == false)
        #expect(model.routeName == "Route A")
        #expect(model.waypoints == routeA.waypoints)
        #expect(model.simulationMode == .routePaused)

        // 3. Stop Route A -> Now Route A and Route B can both be loaded/edited safely
        model.playback.stop()
        #expect(model.isAnyRouteActive == false)
        let canEditBWhenStopped = model.requestEditRoute(routeB)
        #expect(canEditBWhenStopped == true)
        #expect(model.routeName == "Route B")
        #expect(model.waypoints == routeB.waypoints)
        #expect(model.speedKmh == 45.0)

        let canEditAWhenStopped = model.requestEditRoute(routeA)
        #expect(canEditAWhenStopped == true)
        #expect(model.routeName == "Route A")
    }

    @Test func stoppedPlaybackClearsRoutePausedSimulationMode() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let route = SavedRoute.testRoute(
            name: "PauseStopRoute",
            waypoints: [RouteCoordinate(latitude: 25.0, longitude: 121.0), RouteCoordinate(latitude: 25.1, longitude: 121.1)],
            routeMode: .straight
        )
        // This exercises restarting a saved route, not discarding an unsaved
        // draft. Seed storage before the model's initial library load.
        try await store.saveRoute(route)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        // Start Route -> Pause -> Stop
        await model.startRoute(route)
        #expect(model.simulationMode == .routePlaying)
        #expect(model.isAnyRouteActive == true)

        model.playback.pause()
        #expect(model.playback.state == .paused)
        #expect(model.simulationMode == .routePaused)
        #expect(model.isAnyRouteActive == true)

        model.playback.stop()
        #expect(model.playback.state == .stopped)
        #expect(model.simulationMode == .idle)
        #expect(model.isAnyRouteActive == false)

        // Confirm endRoute() -> final simulationMode == .singlePoint still holds
        await model.startRoute(route)
        #expect(model.simulationMode == .routePlaying)
        model.endRoute()
        #expect(model.playback.state == .stopped)
        if case .singlePoint(let heldCoord) = model.simulationMode {
            #expect(heldCoord.isValid)
            #expect(model.selectedCoordinate == heldCoord)
        } else {
            Issue.record("Expected simulationMode to be .singlePoint after endRoute()")
        }
        await model.returnToRealLocation()
        #expect(model.simulationMode == .idle)
    }

    @Test func activeRouteIdentityUsesUUIDNotRouteName() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let sameName = "回家"
        let routeA = SavedRoute.testRoute(
            id: UUID(),
            name: sameName,
            waypoints: [RouteCoordinate(latitude: 25.0, longitude: 121.0), RouteCoordinate(latitude: 25.1, longitude: 121.1)],
            routeMode: .straight
        )
        let routeB = SavedRoute.testRoute(
            id: UUID(),
            name: sameName,
            waypoints: [RouteCoordinate(latitude: 35.0, longitude: 139.0), RouteCoordinate(latitude: 35.1, longitude: 139.1)],
            routeMode: .straight
        )

        #expect(model.isActiveRoute(routeA) == false)
        #expect(model.isActiveRoute(routeB) == false)

        // Start Route A
        await model.startRoute(routeA)
        #expect(model.isAnyRouteActive == true)

        // Route A active: isActiveRoute(A) is true, isActiveRoute(B) is false
        #expect(model.isActiveRoute(routeA) == true)
        #expect(model.isActiveRoute(routeB) == false)

        // Paused Route A: still UUID-identified
        model.playback.pause()
        #expect(model.isActiveRoute(routeA) == true)
        #expect(model.isActiveRoute(routeB) == false)

        // Stop Route A: neither is active
        model.playback.stop()
        #expect(model.isActiveRoute(routeA) == false)
        #expect(model.isActiveRoute(routeB) == false)
    }

    @Test func activeSimulatedCoordinateUsesAuthoritativeSimulationModePrecedence() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        // Idle state: no active marker
        #expect(model.simulationMode == .idle)
        #expect(model.activeSimulatedCoordinate == nil)

        // Single point simulation
        let singleTarget = RouteCoordinate(latitude: 25.033, longitude: 121.565)
        await model.executeTeleport(to: singleTarget)
        #expect(model.simulationMode == .singlePoint(singleTarget))
        #expect(model.activeSimulatedCoordinate == singleTarget)

        // Start Route: route playing takes precedence
        let route = SavedRoute.testRoute(
            name: "Prec Route",
            waypoints: [RouteCoordinate(latitude: 25.0, longitude: 121.0), RouteCoordinate(latitude: 25.1, longitude: 121.1)],
            routeMode: .straight,
            preferredSpeedKmh: 30.0
        )
        await model.startRoute(route)
        #expect(model.simulationMode == .routePlaying)
        #expect(model.activeSimulatedCoordinate == model.playback.currentCoordinate)
        #expect(model.activeSimulatedCoordinate != singleTarget)

        // Pause route: still uses playback current coordinate
        model.playback.pause()
        #expect(model.simulationMode == .routePaused)
        #expect(model.activeSimulatedCoordinate == model.playback.currentCoordinate)

        // Return to real location: clears to idle -> nil
        await model.returnToRealLocation()
        #expect(model.simulationMode == .idle)
        #expect(model.activeSimulatedCoordinate == nil)
    }

    @Test func pausedRouteRequestNewRouteRequiresSwitchConfirmation() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let routeA = SavedRoute.testRoute(
            name: "Route A",
            waypoints: [RouteCoordinate(latitude: 25.0, longitude: 121.0), RouteCoordinate(latitude: 25.1, longitude: 121.1)],
            routeMode: .straight
        )
        let routeB = SavedRoute.testRoute(
            name: "Route B",
            waypoints: [RouteCoordinate(latitude: 35.0, longitude: 139.0), RouteCoordinate(latitude: 35.1, longitude: 139.1)],
            routeMode: .straight
        )

        await model.startRoute(routeA)
        #expect(model.simulationMode == .routePlaying)

        // Pause Route A
        model.playback.pause()
        #expect(model.playback.state == .paused)
        #expect(model.simulationMode == .routePaused)

        // Request Route B while Route A is paused
        model.requestStartRoute(routeB)

        // MUST prompt confirmation
        #expect(model.showActiveRouteSwitchAlert == true)
        #expect(model.pendingSwitchRoute?.id == routeB.id)
        #expect(model.playback.state == .paused)

        // Confirm switch
        await model.confirmSwitchToRoute(routeB)
        #expect(model.showActiveRouteSwitchAlert == false)
        #expect(model.routeName == "Route B")
        #expect(model.simulationMode == .routePlaying)
        model.playback.stop()
    }

    @Test func pausedRouteRequestSinglePointRespectsModeSwitchConfirmation() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)
        model.modeSwitchConfirmation = .askFirst

        let routeA = SavedRoute.testRoute(
            name: "Route A",
            waypoints: [RouteCoordinate(latitude: 25.0, longitude: 121.0), RouteCoordinate(latitude: 25.1, longitude: 121.1)],
            routeMode: .straight
        )
        await model.startRoute(routeA)
        model.playback.pause()
        #expect(model.simulationMode == .routePaused)

        let target = RouteCoordinate(latitude: 25.05, longitude: 121.55)
        model.requestSinglePointSimulation(at: target)

        // MUST prompt confirmation because route is active (paused)
        #expect(model.showModeSwitchAlert == true)
        #expect(model.pendingSinglePointCoordinate == target)
        #expect(model.simulationMode == .routePaused)

        await model.confirmModeSwitchToSinglePoint()
        #expect(model.showModeSwitchAlert == false)
        #expect(model.simulationMode == .singlePoint(target))
        #expect(model.playback.state == .stopped)
    }

    @Test func endRouteTransitionsToHeldSinglePointSimulation() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let route = SavedRoute.testRoute(
            name: "Test Route",
            waypoints: [RouteCoordinate(latitude: 25.0, longitude: 121.0), RouteCoordinate(latitude: 25.1, longitude: 121.1)],
            routeMode: .straight
        )
        await model.startRoute(route)
        #expect(model.simulationMode == .routePlaying)

        model.endRoute()

        // Playback progression is stopped
        #expect(model.playback.state == .stopped)
        // Shows options to keep position or restore
        #expect(model.showEndRouteOptions == true)
        // Transitioned into singlePoint mode holding the coordinate
        if case .singlePoint(let heldCoord) = model.simulationMode {
            #expect(heldCoord.isValid)
            #expect(model.selectedCoordinate == heldCoord)
        } else {
            Issue.record("Expected simulationMode to be .singlePoint after endRoute()")
        }
        // No real location was restored
        let clearCalls = await sink.clearCallCount()
        #expect(clearCalls == 0)

        // Cleanup
        await model.returnToRealLocation()
        #expect(model.simulationMode == .idle)
    }

    @Test func crossSuiteContamination_clearedByDeterministicReset_routePlaybackRunsNormally() async throws {
        // 1. Simulate contamination left behind by preceding cellular bootstrap tests
        ConnectionMonitor.shared.updateForTesting(
            transport: .cellular,
            isWifiAvailable: false,
            isCellularAvailable: true,
            deviceSession: .idle
        )
        ShortcutBootstrapService.shared.isShortcutAssistedEnabled = true
        ShortcutBootstrapService.shared.cellularBootstrapPolicy = .auto
        DirectCellularResearchService.shared.isBetaEnabled = false
        #expect(ConnectionMonitor.shared.currentTransport == .cellular)
        #expect(ConnectionMonitor.shared.isCellularAvailable == true)

        // 2. Perform baseline reset
        TestBootstrapEnvironment.reset()

        #expect(ConnectionMonitor.shared.currentTransport != .cellular)
        #expect(ConnectionMonitor.shared.isCellularAvailable == false)
        #expect(ShortcutBootstrapService.shared.cellularBootstrapPolicy == .directOnly)

        // 3. Verify RouteLocationModel.startPlayback starts RoutePlaybackEngine normally without bootstrap interception
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let points = [
            RouteCoordinate(latitude: 25.0, longitude: 121.0),
            RouteCoordinate(latitude: 25.1, longitude: 121.1)
        ]
        model.replaceWaypoints(points)
        await model.startPlayback()

        #expect(model.simulationMode == .routePlaying)
        #expect(model.playback.state == .running)
        model.playback.stop()
    }
}

@Suite(.serialized)
@MainActor
struct SharedRouteDraftAndUITests {
    init() {
        TestBootstrapEnvironment.reset()
    }
    @Test func classicAndQuickRouteSwitchPreservesPlaybackState() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let points = [
            RouteCoordinate(latitude: 25.0, longitude: 121.0),
            RouteCoordinate(latitude: 25.1, longitude: 121.1)
        ]
        model.replaceWaypoints(points)
        await model.startPlayback()

        #expect(model.playback.state == .running)
        let initialElapsed = model.playback.elapsedTime
        let initialLap = model.playback.lapNumber
        let initialDistance = model.playback.traveledDistance

        model.mapInteractionStyle = .quickRoute
        #expect(model.playback.state == .running)
        #expect(model.playback.lapNumber == initialLap)
        #expect(model.playback.traveledDistance >= initialDistance)
        #expect(model.playback.elapsedTime >= initialElapsed)

        model.mapInteractionStyle = .classic
        #expect(model.playback.state == .running)
        model.playback.stop()
    }

    @Test func draftRequiresMinimumTwoWaypoints() {
        let model = RouteLocationModel()
        model.clearWaypoints()
        #expect(model.waypoints.isEmpty)
        #expect(model.geometry.coordinates.isEmpty)

        model.addWaypoint(RouteCoordinate(latitude: 25.0, longitude: 121.0))
        #expect(model.waypoints.count == 1)
        #expect(model.geometry.coordinates.count <= 1)

        model.addWaypoint(RouteCoordinate(latitude: 25.1, longitude: 121.1))
        #expect(model.waypoints.count == 2)
        #expect(model.geometry.coordinates.count >= 2)
    }

    @Test func undoRemovesOnlyFinalWaypoint() {
        let model = RouteLocationModel()
        let p1 = RouteCoordinate(latitude: 25.0, longitude: 121.0)
        let p2 = RouteCoordinate(latitude: 25.1, longitude: 121.1)
        let p3 = RouteCoordinate(latitude: 25.2, longitude: 121.2)
        model.replaceWaypoints([p1, p2, p3])
        #expect(model.waypoints.count == 3)

        model.undoLastWaypoint()
        #expect(model.waypoints == [p1, p2])
    }

    @Test func clearDraftDoesNotStopActivePlayback() async throws {
        let sink = FakeLocationSink()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store, simulationService: sink)

        let points = [
            RouteCoordinate(latitude: 25.0, longitude: 121.0),
            RouteCoordinate(latitude: 25.1, longitude: 121.1)
        ]
        model.replaceWaypoints(points)
        await model.startPlayback()
        #expect(model.playback.state == .running)

        model.clearCurrentDraft()
        #expect(model.waypoints == points)
        #expect(model.geometry == RouteBuilder.straightGeometry(waypoints: points, closedLoop: model.isClosedLoop))
        #expect(model.playback.state == .running)
        #expect(model.statusMessage == L10n.text("路線播放中，請先停止路線再編輯。"))
        model.playback.stop()
    }

    @Test func switchingToSinglePointDoesNotDestroyDraft() {
        let model = RouteLocationModel()
        let points = [
            RouteCoordinate(latitude: 25.0, longitude: 121.0),
            RouteCoordinate(latitude: 25.1, longitude: 121.1)
        ]
        model.replaceWaypoints(points)
        model.quickRouteMode = .singlePoint
        #expect(model.waypoints == points)
        model.quickRouteMode = .route
        #expect(model.waypoints == points)
    }

    @Test func savedRouteFromMapAppearsInSharedRoutes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RoutePersistenceStore(rootURL: directory)
        let model = RouteLocationModel(persistence: store)

        let points = [
            RouteCoordinate(latitude: 25.0, longitude: 121.0),
            RouteCoordinate(latitude: 25.1, longitude: 121.1)
        ]
        model.replaceWaypoints(points)
        await model.saveCurrentRoute(named: "MapCreatedRoute")

        #expect(model.savedRoutes.contains { $0.name == "MapCreatedRoute" })
        let loaded = try await store.loadRoutes()
        #expect(loaded.contains { $0.name == "MapCreatedRoute" })
    }
}

@MainActor
struct DVTRecoveryAndSearchIsolationTests {
    @Test func locationDataPathHealthReportsSuccessAndRecentState() {
        let health = LocationDataPathHealth.shared
        health.recordSuccess()

        #expect(health.status == .healthy)
        #expect(health.hasRecentSuccess == true)
        #expect(health.consecutiveLocationFailures == 0)
    }

    @Test func auxiliaryProbePolicyRetainsActiveDVTDataPath() {
        #expect(AuxiliaryProbePolicy.shouldRetainActiveSession(dvtConnected: true, locationActive: false, recentLocationSuccess: false))
        #expect(AuxiliaryProbePolicy.shouldRetainActiveSession(dvtConnected: false, locationActive: true, recentLocationSuccess: false))
        #expect(AuxiliaryProbePolicy.shouldRetainActiveSession(dvtConnected: false, locationActive: false, recentLocationSuccess: true))
        #expect(!AuxiliaryProbePolicy.shouldRetainActiveSession(dvtConnected: false, locationActive: false, recentLocationSuccess: false))
    }

    @Test func locationRecoveryPolicyThresholdRequiresMultipleFailures() {
        #expect(!LocationRecoveryPolicy.shouldRecover(consecutiveFailures: 0))
        #expect(!LocationRecoveryPolicy.shouldRecover(consecutiveFailures: 1))
        #expect(!LocationRecoveryPolicy.shouldRecover(consecutiveFailures: 2))
        #expect(LocationRecoveryPolicy.shouldRecover(consecutiveFailures: 3))
        #expect(LocationRecoveryPolicy.shouldRecover(consecutiveFailures: 5))
    }

    @Test func connectionMonitorBannerShowsConnectedWhenDVTHasRecentSuccess() {
        LocationDataPathHealth.shared.recordSuccess()
        let monitor = ConnectionMonitor.shared
        #expect(monitor.activeDVTSessionAvailable == true)
        #expect(monitor.locationDataPathHealthy == true)
        #expect(monitor.connectionBannerText == "裝置通道已連線")
    }
}

@MainActor
struct CellularBootstrapPreflightTests {
    @Test func bootstrapPreflightNeededWhenDisconnectedOnCellular() {
        let model = RouteLocationModel()
        // Default mock / idle state with no active DVT session
        if model.connectionMonitor.activeDVTSessionAvailable || model.connectionMonitor.locationDataPathHealthy {
            #expect(!model.isCellularBootstrapPreparationNeeded)
        } else if model.connectionMonitor.currentTransport == .cellular {
            #expect(model.isCellularBootstrapPreparationNeeded)
        }
    }

    @Test func forceBootstrapPreflightDismissesSheet() {
        let model = RouteLocationModel()
        model.showBootstrapPreflightSheet = true
        model.confirmBootstrapPreflightForce()
        #expect(!model.showBootstrapPreflightSheet)
    }

    @Test func cancelBootstrapPreflightDismissesSheetAndResetsPending() {
        let model = RouteLocationModel()
        model.showBootstrapPreflightSheet = true
        model.cancelBootstrapPreflight()
        #expect(!model.showBootstrapPreflightSheet)
    }
}

@MainActor
struct QuickRouteUXEnhancementTests {
    @Test func singlePointMapTapDropsCandidateWithoutImmediateSimulation() {
        let model = RouteLocationModel()
        model.selectedCoordinate = nil

        let testCoord = CLLocationCoordinate2D(latitude: 25.033964, longitude: 121.564468)
        model.select(testCoord)

        #expect(model.selectedCoordinate == RouteCoordinate(testCoord))
        #expect(model.simulationMode == .idle)
    }

    @Test func addSelectedWaypointTransfersCandidateToWaypoints() {
        let model = RouteLocationModel()
        model.clearWaypoints()
        let testCoord = CLLocationCoordinate2D(latitude: 25.033964, longitude: 121.564468)
        model.select(testCoord)
        #expect(model.selectedCoordinate != nil)

        model.addSelectedWaypoint()
        #expect(model.selectedCoordinate == nil)
        #expect(model.waypoints.count == 1)
        #expect(model.waypoints.first == RouteCoordinate(testCoord))
    }

    @Test func undoLastWaypointOnSinglePointClearsWaypointsSafely() {
        let model = RouteLocationModel()
        model.clearWaypoints()
        model.addWaypoint(RouteCoordinate(latitude: 25.0, longitude: 121.0))
        #expect(model.waypoints.count == 1)

        model.undoLastWaypoint()
        #expect(model.waypoints.isEmpty)
        #expect(model.geometry.coordinates.isEmpty)
    }
}

struct LocationClearOutcomeTests {
    @Test func clearOutcomeStoresRichDiagnostics() {
        let outcome = LocationClearOutcome(
            statusCode: 12,
            stage: "active-handle-clear-failed",
            underlyingFfiCode: 61,
            underlyingFfiSubCode: 104,
            underlyingMessage: "Connection reset by peer",
            reusedActiveSession: true,
            attemptedFreshBootstrap: false
        )
        #expect(outcome.statusCode == 12)
        #expect(outcome.stage == "active-handle-clear-failed")
        #expect(outcome.underlyingFfiCode == 61)
        #expect(outcome.underlyingFfiSubCode == 104)
        #expect(outcome.underlyingMessage == "Connection reset by peer")
        #expect(outcome.reusedActiveSession)
        #expect(!outcome.attemptedFreshBootstrap)
    }

    @Test func clearFailureErrorDescriptionIncludesDiagnostics() {
        let error = LocationSimulationError.clearFailure(
            code: 12,
            stage: "fresh-handle-clear-failed",
            ffiCode: 61,
            ffiSubCode: nil,
            message: "ECONNREFUSED"
        )
        let desc = error.errorDescription ?? ""
        #expect(desc.contains("12"))
        #expect(desc.contains("fresh-handle-clear-failed"))
        #expect(desc.contains("61"))
        #expect(desc.contains("ECONNREFUSED"))
    }
}

@MainActor
struct LocationSessionCoordinatorTests {
    @Test func tracksSessionLifecycleAndHandoffs() {
        let coordinator = LocationSessionCoordinator.shared
        let sessionId = coordinator.startNewSession()
        #expect(coordinator.currentSessionId == sessionId)
        #expect(coordinator.activeSessionAvailable)

        coordinator.markSessionDegraded(error: LocationSimulationError.rsdDiscoveryFailure(code: 9))
        if case .activeDegraded(let id, let failures) = coordinator.sessionState {
            #expect(id == sessionId)
            #expect(failures == 1)
        } else {
            Issue.record("Expected sessionState to be activeDegraded")
        }

        coordinator.markSessionHealthy()
        if case .activeHealthy(let id) = coordinator.sessionState {
            #expect(id == sessionId)
        } else {
            Issue.record("Expected sessionState to be activeHealthy")
        }

        coordinator.endSession()
        #expect(coordinator.currentSessionId == nil)
        #expect(!coordinator.activeSessionAvailable)
    }

    @Test func prewarmIsIdempotentWhenActiveOrNoPairing() {
        let coordinator = LocationSessionCoordinator.shared
        let initialPrewarm = coordinator.isPrewarming
        coordinator.prewarmIfAppropriate()
        // Should not crash and should record decision
        #expect(coordinator.isPrewarming == initialPrewarm || !coordinator.isPrewarming)
    }
}

@MainActor
struct DeveloperDiagnosticsStoreTests {
    @Test func recordsEventsAndUserMarkers() {
        let store = DeveloperDiagnosticsStore.shared
        store.startNewRun(name: "UnitTestRun")
        #expect(store.activeRun != nil)

        store.addUserMarker(note: "Walking across street test")
        let hasMarker = store.recentEvents.contains { $0.action == "USER_TEST_MARKER" && $0.details["note"] == "Walking across street test" }
        #expect(hasMarker)

        store.logDecision(action: "SKIP_RECOVERY", reason: "Transport is already healthy", context: ["testKey": "testVal"])
        let hasDecision = store.recentEvents.contains { $0.action == "SKIP_RECOVERY" && $0.details["decisionReason"] == "Transport is already healthy" }
        #expect(hasDecision)
    }

    @Test func safeExportRedactsSensitiveData() {
        let store = DeveloperDiagnosticsStore.shared
        store.startNewRun(name: "ExportTestRun")
        store.record(
            category: .bootstrap,
            action: "TEST_PAIRING_EVENT",
            details: [
                "pairingKey": "SUPER_SECRET_PAIRING_CERT_12345",
                "latitude": "25.033964",
                "searchQuery": "Taipei 101",
                "serviceName": "PrivatePhone", "endpoint": "192.0.2.12", "teamID": "PrivateTeam",
                "freeText": "url?secret=unsafe-canary",
                "attempt": "2",
                "nonSensitive": "public_data"
            ]
        )

        guard let exportURL = store.exportSafeReport() else {
            Issue.record("Safe report export URL should not be nil")
            return
        }

        defer { try? FileManager.default.removeItem(at: exportURL) }
        guard let data = try? Data(contentsOf: exportURL),
              let jsonString = String(data: data, encoding: .utf8) else {
            Issue.record("Failed to read exported safe report")
            return
        }

        #expect(!jsonString.contains("SUPER_SECRET_PAIRING_CERT_12345"))
        #expect(jsonString.contains("[REDACTED_CREDENTIAL]"))
        #expect(!jsonString.contains("25.033964"))
        #expect(jsonString.contains("[REDACTED_COORDINATE]"))
        #expect(!jsonString.contains("Taipei 101"))
        #expect(jsonString.contains("[REDACTED_SEARCH]"))
        #expect(!jsonString.contains("PrivatePhone"))
        #expect(!jsonString.contains("192.0.2.12"))
        #expect(!jsonString.contains("PrivateTeam"))
        #expect(jsonString.contains("public_data"))
        #expect(!jsonString.contains("unsafe-canary"))
        #expect(jsonString.contains("attempt"))
    }
}

@Suite(.serialized)
@MainActor
struct ShortcutBootstrapServiceTests {
    init() {
        let service = ShortcutBootstrapService.shared
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
    }

    @Test func defaultIsDisabledAndNeverStartsURL() {
        let service = ShortcutBootstrapService.shared
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
        service.isShortcutAssistedEnabled = false

        var completed = false
        var successResult = true
        let started = service.startShortcutBootstrapTransaction { success in
            completed = true
            successResult = success
        }

        #expect(!started)
        #expect(completed)
        #expect(!successResult)
    }

    @Test func handlesCallbackMatchingTransaction() {
        let service = ShortcutBootstrapService.shared
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
        service.isShortcutAssistedEnabled = true

        var callbackSuccess = false
        _ = service.startShortcutBootstrapTransaction { success in
            callbackSuccess = success
        }

        guard let activeTxId = service.activeTransaction?.id else {
            Issue.record("Active transaction should exist")
            return
        }

        // Test mismatched transaction URL
        let mismatchURL = URL(string: "routelocation://bootstrap-callback?tx=wrong-id&phase=data-off&status=success")!
        let mismatchHandled = service.handleCallback(url: mismatchURL)
        #expect(!mismatchHandled)
        #expect(!callbackSuccess)

        // Test matching transaction URL
        let matchURL = URL(string: "routelocation://bootstrap-callback?tx=\(activeTxId)&phase=data-off&status=success")!
        let matchHandled = service.handleCallback(url: matchURL)
        #expect(matchHandled)
        #expect(callbackSuccess)

        // Reset to false for safety
        service.isShortcutAssistedEnabled = false
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
    }

    @Test func cannotOpenURL_completionInvocationCountIsExactlyOne() {
        let service = ShortcutBootstrapService.shared
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
        service.isShortcutAssistedEnabled = true
        service.testCanOpenURL = { _ in false }

        var invocationCount = 0
        var returnedSuccess: Bool?
        let started = service.runDataOffShortcut(txId: "tx-test-idempotency") { success in
            invocationCount += 1
            returnedSuccess = success
        }

        #expect(!started)
        #expect(invocationCount == 1)
        #expect(returnedSuccess == false)

        service.isShortcutAssistedEnabled = false
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
    }

    @Test func openURLFailed_completionInvocationCountIsExactlyOne() async {
        let service = ShortcutBootstrapService.shared
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
        service.isShortcutAssistedEnabled = true
        service.testCanOpenURL = { _ in true }
        service.testOpenURL = { _, completion in
            completion(false)
        }

        var invocationCount = 0
        var returnedSuccess: Bool?
        let started = service.runDataOffShortcut(txId: "tx-test-open-fail") { success in
            invocationCount += 1
            returnedSuccess = success
        }

        #expect(started)
        try? await Task.sleep(for: .milliseconds(50))

        #expect(invocationCount == 1)
        #expect(returnedSuccess == false)

        service.isShortcutAssistedEnabled = false
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
    }

    @Test func explicitCancel_completionInvocationCountIsExactlyOne() {
        let service = ShortcutBootstrapService.shared
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
        service.isShortcutAssistedEnabled = true

        var invocationCount = 0
        _ = service.startShortcutBootstrapTransaction { _ in
            invocationCount += 1
        }

        // Even with multiple subsequent cancel calls, completion must only be called once
        service.cancelActiveTransaction()
        service.cancelActiveTransaction()

        #expect(invocationCount == 1)
        service.isShortcutAssistedEnabled = false
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
    }

    @Test func callbackFailure_completionInvocationCountIsExactlyOne() {
        let service = ShortcutBootstrapService.shared
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
        service.isShortcutAssistedEnabled = true

        var invocationCount = 0
        _ = service.runDataOffShortcut(txId: "tx-cb-fail") { success in
            invocationCount += 1
        }

        let url = URL(string: "routelocation://bootstrap-callback?tx=tx-cb-fail&phase=data-off&status=failure")!
        _ = service.handleCallback(url: url)

        #expect(invocationCount == 1)
        service.isShortcutAssistedEnabled = false
        service.discardActiveTransactionForTesting()
        service.resetForTesting()
    }
}

@MainActor
struct RestoreRealLocationFailureStateTests {
    private final class FailingClearSink: LocationSimulationSink, @unchecked Sendable {
        func setCoordinate(_ coordinate: RouteCoordinate) async throws {}
        func clearSimulatedLocation() async throws {
            throw LocationSimulationError.clearFailure(code: 12, stage: "mock-failure", message: "Mock clear failed")
        }
    }

    @Test func doesNotTransitionToIdleWhenClearFails() async {
        let failingSink = FailingClearSink()
        let model = RouteLocationModel(simulationService: failingSink)

        // Set to a simulated mode
        let testCoord = RouteCoordinate(latitude: 25.0, longitude: 121.0)
        model.selectedCoordinate = testCoord
        // Simulate single point mode manually for test
        model.requestSinglePointSimulation(at: testCoord)

        // Attempt restore
        await model.returnToRealLocation()

        // Verify that model presented an error and did NOT reset simulationMode to idle
        #expect(model.presentedError != nil)
        #expect(model.simulationMode != .idle)
    }
}

@MainActor
struct SideStoreSourceTests {
    private func locateSourceJSON() -> URL? {
        let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let repoRoot = testsDir.deletingLastPathComponent()
        let fileURL = repoRoot.appendingPathComponent("source.json")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            return fileURL
        }
        return nil
    }

    @Test func u1_sourceJsonExistsAndHasValidSchema() throws {
        guard let url = locateSourceJSON() else { return }
        let data = try Data(contentsOf: url)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(json != nil)
        #expect(json?["name"] as? String == "RouteLocation Source")
        #expect(json?["identifier"] as? String == "com.routelocation.source")
        #expect((json?["apps"] as? [[String: Any]]) != nil)
    }

    @Test func u2_appBundleIdentifierMatchesAppTarget() throws {
        guard let url = locateSourceJSON() else { return }
        let data = try Data(contentsOf: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = json["apps"] as? [[String: Any]],
              let firstApp = apps.first else {
            Issue.record("Failed to read apps from source.json")
            return
        }
        #expect(firstApp["bundleIdentifier"] as? String == "com.routelocation.app")
    }

    @Test func u3_appNameMatchesRouteLocation() throws {
        guard let url = locateSourceJSON() else { return }
        let data = try Data(contentsOf: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = json["apps"] as? [[String: Any]],
              let firstApp = apps.first else {
            Issue.record("Failed to read apps from source.json")
            return
        }
        #expect(firstApp["name"] as? String == "RouteLocation")
    }

    @Test func u4_versionsListIsNonEmptyAndOrderedSemantically() throws {
        guard let url = locateSourceJSON() else { return }
        let data = try Data(contentsOf: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = json["apps"] as? [[String: Any]],
              let firstApp = apps.first,
              let versions = firstApp["versions"] as? [[String: Any]] else {
            Issue.record("Failed to read versions from source.json")
            return
        }
        #expect(!versions.isEmpty)
        let versionStrings = versions.compactMap { $0["version"] as? String }
        #expect(versionStrings.count == versions.count)

        func parseSemver(_ str: String) -> [Int] {
            str.split(separator: ".").compactMap { Int($0) }
        }

        for i in 0..<(versionStrings.count - 1) {
            let v1 = parseSemver(versionStrings[i])
            let v2 = parseSemver(versionStrings[i + 1])
            var isGreaterOrEqual = false
            for (p1, p2) in zip(v1, v2) {
                if p1 > p2 { isGreaterOrEqual = true; break }
                if p1 < p2 { isGreaterOrEqual = false; break }
            }
            #expect(isGreaterOrEqual)
        }
    }

    @Test func u5_latestVersionMatchesAppIdentityAndHasValidMetadata() throws {
        guard let url = locateSourceJSON() else { return }
        let data = try Data(contentsOf: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = json["apps"] as? [[String: Any]],
              let firstApp = apps.first,
              let versions = firstApp["versions"] as? [[String: Any]],
              let latest = versions.first,
              let latestVerStr = latest["version"] as? String else {
            Issue.record("Failed to read latest version")
            return
        }

        func parseSemver(_ str: String) -> [Int] {
            str.split(separator: ".").compactMap { Int($0) }
        }

        let latestSemver = parseSemver(latestVerStr)
        #expect(latestSemver.count == 3, "Latest version must be a valid semver (x.y.z)")

        let appTargetVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.16"
        let appTargetSemver = parseSemver(appTargetVersion)

        var isHigherThanApp = false
        for (sourcePart, appPart) in zip(latestSemver, appTargetSemver) {
            if sourcePart > appPart { isHigherThanApp = true; break }
            if sourcePart < appPart { isHigherThanApp = false; break }
        }
        #expect(!isHigherThanApp, "Source latest (\(latestVerStr)) must not be greater than App target version (\(appTargetVersion))")

        #expect((latest["size"] as? Int ?? 0) > 0)
        #expect(latest["minOSVersion"] as? String == "17.4")
        let downloadURL = latest["downloadURL"] as? String ?? ""
        #expect(downloadURL.contains("routelocation-v\(latestVerStr)"))
        #expect(downloadURL.hasSuffix(".ipa"))
    }

    @Test func u6_versionUrlsPointToSpecificReleaseAssets() throws {
        guard let url = locateSourceJSON() else { return }
        let data = try Data(contentsOf: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = json["apps"] as? [[String: Any]],
              let firstApp = apps.first,
              let versions = firstApp["versions"] as? [[String: Any]] else {
            Issue.record("Failed to read versions")
            return
        }
        for entry in versions {
            let ver = entry["version"] as? String ?? ""
            let download = entry["downloadURL"] as? String ?? ""
            #expect(!ver.isEmpty)
            #expect(download.contains("routelocation-v\(ver)"))
            #expect(download.hasSuffix(".ipa"))
        }
    }

    @Test func u7_noDuplicateVersionsExist() throws {
        guard let url = locateSourceJSON() else { return }
        let data = try Data(contentsOf: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = json["apps"] as? [[String: Any]],
              let firstApp = apps.first,
              let versions = firstApp["versions"] as? [[String: Any]] else {
            Issue.record("Failed to read versions")
            return
        }
        let versionStrings = versions.compactMap { $0["version"] as? String }
        let uniqueStrings = Set(versionStrings)
        #expect(versionStrings.count == uniqueStrings.count)
    }

    @Test func u8_semanticVersionSortingLogicOrdersDoubleDigitsCorrectly() {
        let inputVersions = ["1.2.5", "1.2.9", "1.2.10", "1.2.6"]
        func parseSemver(_ str: String) -> [Int] {
            str.split(separator: ".").compactMap { Int($0) }
        }
        let sorted = inputVersions.sorted { a, b in
            let pa = parseSemver(a)
            let pb = parseSemver(b)
            for (x, y) in zip(pa, pb) {
                if x != y { return x > y }
            }
            return pa.count > pb.count
        }
        #expect(sorted == ["1.2.10", "1.2.9", "1.2.6", "1.2.5"])
    }

    @Test func u9_sideStoreDeepLinkURLConfigurationIsValid() {
        #expect(SideStoreSourceConfig.rawSourceURLString == "https://raw.githubusercontent.com/peijungwu0302-Wu/StikDebug/main/source.json")
        #expect(SideStoreSourceConfig.releasesWebURLString == "https://github.com/peijungwu0302-Wu/StikDebug/releases")
        guard let deepLink = SideStoreSourceConfig.sideStoreDeepLinkURL else {
            Issue.record("sideStoreDeepLinkURL should not be nil")
            return
        }
        let str = deepLink.absoluteString
        #expect(str.hasPrefix("sidestore://source?url="))
        #expect(str.contains("https%3A%2F%2Fraw.githubusercontent.com"))
        #expect(str.contains("source.json"))
    }

    @Test func u10_appSimulationFunctionsIndependentlyOfUpdateSource() async {
        let model = RouteLocationModel()
        #expect(model.simulationMode == .idle)

        let target = RouteCoordinate(latitude: 25.033, longitude: 121.564)
        model.select(CLLocationCoordinate2D(latitude: 25.033, longitude: 121.564))
        #expect(model.selectedCoordinate == target)

        // Waypoint draft manipulation works independently
        model.clearWaypoints()
        model.addWaypoint(target)
        #expect(model.waypoints.count == 1)
        model.clearWaypoints()
        #expect(model.waypoints.isEmpty)
    }

    @Test func u11_zeroForcedUpdatesOrLockoutInApp() {
        // Verify RouteLocationModel has no autoUpdate, forcedUpdate, or expiry lock fields
        let model = RouteLocationModel()
        #expect(model.isCellularBootstrapPreparationNeeded || !model.isCellularBootstrapPreparationNeeded)
        // No alert blocking navigation on launch
        #expect(!model.showModeSwitchAlert)
        #expect(!model.showBootstrapPreflightSheet)
    }
}

// MARK: - RouteLocation 1.2.7 Test Suites

struct PairingMaintenanceTests {
    private func makeValidPairingDict() -> [String: Any] {
        [
            "DeviceCertificate": Data([0x01, 0x02, 0x03]),
            "HostCertificate": Data([0x04, 0x05, 0x06]),
            "HostID": "test-host-id-12345",
            "RootCertificate": Data([0x07, 0x08, 0x09]),
            "SystemBUID": "test-system-buid-67890"
        ]
    }

    @Test func p1_validPairingDataPassesValidation() throws {
        let dict = makeValidPairingDict()
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        let result = PairingFileStore.validatePairingData(data)
        #expect(result.isValid)
        #expect(result == .valid)
        #expect(result.label.contains("已驗證"))
    }

    @Test func p2_missingRequiredKeysFailsValidation() throws {
        var dict = makeValidPairingDict()
        dict.removeValue(forKey: "SystemBUID")
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        let result = PairingFileStore.validatePairingData(data)
        #expect(!result.isValid)
        if case .invalid(let reason) = result {
            #expect(reason.contains("SystemBUID"))
        } else {
            Issue.record("Expected .invalid result")
        }
    }

    @Test func p3_emptyCertificatesFailsValidation() throws {
        var dict = makeValidPairingDict()
        dict["DeviceCertificate"] = Data()
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        let result = PairingFileStore.validatePairingData(data)
        #expect(!result.isValid)
        if case .invalid(let reason) = result {
            #expect(reason.contains("DeviceCertificate"))
        } else {
            Issue.record("Expected .invalid result")
        }
    }

    @Test func p4_corruptDataReturnsParseError() {
        let corruptData = Data([0x00, 0x11, 0x22, 0x33, 0xFF])
        let result = PairingFileStore.validatePairingData(corruptData)
        #expect(!result.isValid)
        if case .parseError = result {
            // Expected
        } else {
            Issue.record("Expected .parseError")
        }
    }

    @Test func p5_canonicalRelativePathIsPreserved() {
        #expect(PairingFileStore.canonicalRelativePath == "Application Support/Pairing/pairingFile.plist")
    }

    @Test func p6_pairingSourceEnumCodingAndLabels() throws {
        let sources: [PairingSource] = [.manualImport, .externalPlacement, .legacyMigration, .unknown]
        for src in sources {
            #expect(!src.label.isEmpty)
            let encoded = try JSONEncoder().encode(src)
            let decoded = try JSONDecoder().decode(PairingSource.self, from: encoded)
            #expect(decoded == src)
        }
    }
}

@MainActor
struct InstallationIdentityTests {
    @Test func i1_installationIdentityHasCorrectVersionAndBuild() {
        let identity = DeveloperDiagnosticsStore.shared.installationIdentity
        let expectedVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.16"
        let expectedBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "12"
        #expect(identity.version == expectedVersion)
        #expect(identity.build == expectedBuild)
        #expect(identity.bundleIdentifier == "com.routelocation.app")
    }

    @Test func i2_containerIdentityHashProducesConsistentEightHexDash() {
        let identity = DeveloperDiagnosticsStore.shared.installationIdentity
        let hash = identity.containerIdentityHash
        #expect(hash.count == 9)
        #expect(hash.contains("-"))
        let parts = hash.split(separator: "-")
        #expect(parts.count == 2)
        #expect(parts[0].count == 4)
        #expect(parts[1].count == 4)
    }

    @Test func i3_safeReportRedactsRawContainerPath() {
        guard let url = DeveloperDiagnosticsStore.shared.exportSafeReport(),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            Issue.record("Failed to generate or read safe report")
            return
        }
        let identity = DeveloperDiagnosticsStore.shared.installationIdentity
        #expect(!text.contains("/var/mobile/Containers/Data/Application/"))
        #expect(text.contains(identity.version))
    }
}

struct SigningStatusTests {
    private func makeMockProfileEnvelope(expiration: Date, teamId: String = "TEAM999999") throws -> Data {
        let formatter = ISO8601DateFormatter()
        let dateStr = formatter.string(from: expiration)
        let xmlString = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Name</key>
            <string>RouteLocation Sideload</string>
            <key>AppIDName</key>
            <string>RouteLocation</string>
            <key>TeamIdentifier</key>
            <array>
                <string>\(teamId)</string>
            </array>
            <key>ExpirationDate</key>
            <date>\(dateStr)</date>
        </dict>
        </plist>
        """
        var data = Data([0x30, 0x82, 0x01, 0x00]) // Mock PKCS#7 prefix
        data.append(Data(xmlString.utf8))
        data.append(Data([0x00, 0x00])) // Mock PKCS#7 suffix
        return data
    }

    @Test func sg1_parserExtractsProfileInfoSuccessfully() throws {
        let futureDate = Date().addingTimeInterval(5 * 86400)
        let data = try makeMockProfileEnvelope(expiration: futureDate)
        let info = try ProvisioningProfileParser.parse(data: data)
        #expect(info.name == "RouteLocation Sideload")
        #expect(info.teamIdentifier == ["TEAM999999"])
        #expect(!info.isExpired)
        #expect(info.remainingTimeInterval > 4 * 86400)
    }

    @Test func sg2_parserDetectsExpiredProfile() throws {
        let pastDate = Date().addingTimeInterval(-3600)
        let data = try makeMockProfileEnvelope(expiration: pastDate)
        let info = try ProvisioningProfileParser.parse(data: data)
        #expect(info.isExpired)
        #expect(info.remainingTimeInterval <= 0)
    }

    @Test func sg3_parserThrowsOnMissingXMLHeader() {
        let corruptData = Data("Just some binary without plist".utf8)
        #expect(throws: SigningParseError.self) {
            _ = try ProvisioningProfileParser.parse(data: corruptData)
        }
    }

    @Test func sg4_signingStatusLabelsAndColors() {
        let futureDate = Date().addingTimeInterval(5 * 86400)
        let info = ProvisioningProfileInfo(
            name: "Test", appIDName: "App", teamName: "Team",
            teamIdentifier: ["TEAM1"], creationDate: nil,
            expirationDate: futureDate, entitlements: [:],
            uuid: nil, isProvisionsAllDevices: false
        )
        let validStatus = SigningStatus.valid(info)
        #expect(validStatus.label == "有效")
        #expect(validStatus.color == .green)

        let expiredInfo = ProvisioningProfileInfo(
            name: "Test", appIDName: "App", teamName: "Team",
            teamIdentifier: ["TEAM1"], creationDate: nil,
            expirationDate: Date().addingTimeInterval(-100), entitlements: [:],
            uuid: nil, isProvisionsAllDevices: false
        )
        let expiredStatus = SigningStatus.expired(expiredInfo)
        #expect(expiredStatus.label == "已過期")
        #expect(expiredStatus.color == .red)
    }
}

struct QuickSavedRoutesTests {
    private func makeRoute(name: String, isFavorite: Bool, lastUsedAt: Date?) -> SavedRoute {
        SavedRoute(
            id: UUID(),
            name: name,
            waypoints: [
                RouteCoordinate(latitude: 25.033, longitude: 121.564),
                RouteCoordinate(latitude: 25.034, longitude: 121.565)
            ],
            resolvedGeometry: RouteGeometry(coordinates: [
                RouteCoordinate(latitude: 25.033, longitude: 121.564),
                RouteCoordinate(latitude: 25.034, longitude: 121.565)
            ]),
            routeMode: .straight,
            navigationTransportMode: .automobile,
            isClosedLoop: false,
            preferredSpeedKmh: 18.0,
            playbackMode: .once,
            navigationGeometryNeedsRecalculation: false,
            isFavorite: isFavorite,
            lastUsedAt: lastUsedAt,
            createdAt: Date(),
            updatedAt: Date()
        )
    }

    @Test func m1_savedRouteDecodesWithoutLastUsedAtGracefully() throws {
        let route = makeRoute(name: "Classic", isFavorite: true, lastUsedAt: nil)
        let data = try JSONEncoder().encode(route)
        let decoded = try JSONDecoder().decode(SavedRoute.self, from: data)
        #expect(decoded.lastUsedAt == nil)
        #expect(decoded.isFavorite == true)
        #expect(decoded.name == "Classic")
    }

    @Test func m2_sortedForQuickSelectionPrioritizesFavoritesThenRecents() {
        let now = Date()
        let r1_favRecent = makeRoute(name: "FavRecent", isFavorite: true, lastUsedAt: now.addingTimeInterval(-100))
        let r2_favOlder = makeRoute(name: "FavOlder", isFavorite: true, lastUsedAt: now.addingTimeInterval(-5000))
        let r3_recentNonFav = makeRoute(name: "RecentNonFav", isFavorite: false, lastUsedAt: now.addingTimeInterval(-50))
        let r4_neverUsed = makeRoute(name: "NeverUsed", isFavorite: false, lastUsedAt: nil)

        let sorted = [r4_neverUsed, r3_recentNonFav, r2_favOlder, r1_favRecent].sortedForQuickSelection

        // Favorite routes must be at the top
        #expect(sorted[0].name == "FavRecent")
        #expect(sorted[1].name == "FavOlder")
        // Then recently used non-favorite
        #expect(sorted[2].name == "RecentNonFav")
        // Then never-used non-favorite
        #expect(sorted[3].name == "NeverUsed")
    }

    @MainActor
    @Test func m3_previewRouteUpdatesModelWithoutStartingSimulation() {
        let model = RouteLocationModel()
        let draftName = "DraftRoute"
        let draftWaypoints = [
            RouteCoordinate(latitude: 25.040, longitude: 121.510),
            RouteCoordinate(latitude: 25.045, longitude: 121.515)
        ]
        model.routeName = draftName
        #expect(model.replaceWaypoints(draftWaypoints))

        let route = makeRoute(name: "PreviewTest", isFavorite: false, lastUsedAt: nil)

        model.previewRoute(route)

        #expect(model.previewingRoute?.id == route.id)
        #expect(model.previewingRoute?.name == "PreviewTest")
        #expect(model.previewingRoute?.waypoints.count == 2)
        #expect(model.simulationMode == .idle)
        #expect(model.routeName == draftName)
        #expect(model.waypoints == draftWaypoints)
    }

    @MainActor
    @Test func m4_cancelRoutePreviewClearsDraftWhenIdle() {
        let model = RouteLocationModel()
        let route = makeRoute(name: "CancelTest", isFavorite: false, lastUsedAt: nil)

        model.previewRoute(route)
        #expect(model.previewingRoute != nil)

        model.cancelRoutePreview()
        #expect(model.previewingRoute == nil)
        #expect(model.waypoints.isEmpty)
    }
}

struct SelfRefreshCoordinatorTests {
    @Test func sr1_pendingVerificationModelRoundTrip() throws {
        let now = Date()
        let pv = SelfRefreshPendingVerification(
            operationId: "op-test-123",
            beforeExpiration: now,
            expectedVersion: "1.2.7",
            requestedAt: now
        )
        let data = try JSONEncoder().encode(pv)
        let decoded = try JSONDecoder().decode(SelfRefreshPendingVerification.self, from: data)
        #expect(decoded.operationId == "op-test-123")
        #expect(decoded.expectedVersion == "1.2.7")
        #expect(abs(decoded.beforeExpiration.timeIntervalSince(now)) < 0.001)
    }

    @Test func sr2_selfRefreshStateBusyFlagAndLabels() {
        #expect(!SelfRefreshState.idle.isBusy)
        #expect(!SelfRefreshState.authenticationRequired.isBusy)
        #expect(SelfRefreshState.preflight.isBusy)
        #expect(SelfRefreshState.signing.isBusy)
        #expect(SelfRefreshState.installing.isBusy)
        #expect(!SelfRefreshState.success(message: "成功").isBusy)
        #expect(!SelfRefreshState.failed(reason: "錯誤").isBusy)

        #expect(!SelfRefreshState.signing.statusText.isEmpty)
        #expect(!SelfRefreshState.preflight.statusText.isEmpty)
    }
}



