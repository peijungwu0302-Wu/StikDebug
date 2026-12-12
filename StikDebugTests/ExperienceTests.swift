import Foundation
import Testing
@testable import RouteLocation

struct ExperienceTests {
    @Test func importReadIsBoundedAndNeverTruncates() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = Data(repeating: 1, count: 65537)
        try bytes.write(to: file)
        let result = try CoordinateImportParser.readFile(file, maxBytes: bytes.count)
        #expect(result == bytes)
        #expect(throws: CocoaError.self) {
            _ = try CoordinateImportParser.readFile(file, maxBytes: bytes.count - 1)
        }
    }

    @Test func duplicateCaseKeysDoNotCrashTheImporter() throws {
        let points = try CoordinateImportParser.parseInline(#"[{"lat":1,"LAT":2,"lon":3},{"lat":25,"lon":121}]"#)
        #expect(points == [RouteCoordinate(latitude: 25, longitude: 121)])
    }

    @MainActor @Test func draftStepFollowsTypedSpeedInsteadOfPreviousEngineSpeed() {
        let model = RouteLocationModel()
        let original = model.speedKmh
        defer { model.speedKmh = original }
        model.setPlaybackSpeed(18.7)
        model.speedKmh = 5
        model.adjustPlaybackSpeed(by: 0.1)
        #expect(abs(model.speedKmh - 5.1) < 0.0001)
        model.adjustPlaybackSpeed(by: -0.1)
        #expect(abs(model.speedKmh - 5) < 0.0001)
    }

    @Test func failedRemovalPreservesCanonicalUntilRetry() throws {
        let first = URL(fileURLWithPath: "/mock/first")
        let second = URL(fileURLWithPath: "/mock/second")
        let canonical = URL(fileURLWithPath: "/mock/main")
        var remaining: Set<URL> = [first, second, canonical]
        do {
            try PairingFileStore.removeCopies([first, second], canonical: canonical) { file in
                if file == second { throw CocoaError(.fileWriteNoPermission) }
                remaining.remove(file)
            }
            Issue.record("Deletion error was swallowed")
        } catch let error as CocoaError {
            #expect(error.code == .fileWriteNoPermission)
        }
        #expect(remaining == Set([second, canonical]))
        try PairingFileStore.removeCopies([first, second], canonical: canonical) { file in
            if remaining.remove(file) == nil { throw CocoaError(.fileNoSuchFile) }
        }
        #expect(remaining.isEmpty)
    }

    @Test func signingRecheckIsBoundedAndVersionSpecific() {
        let now = Date(timeIntervalSince1970: 1000)
        let pending = SelfRefreshPendingVerification(operationId: "A", beforeExpiration: now,
                                                      expectedVersion: "1", requestedAt: now)
        #expect(pending.canRecheck(at: now.addingTimeInterval(7), version: "1"))
        #expect(!pending.canRecheck(at: now.addingTimeInterval(600), version: "1"))
        #expect(!pending.canRecheck(at: now, version: "2"))
        #expect(!pending.canRecheck(at: now.addingTimeInterval(-1), version: "1"))
    }

    @Test func cacheDropsExpiredAndRetainsNewestEntries() {
        let now = Date(timeIntervalSince1970: 5000000)
        func entry(_ age: Double) -> PlaceInfo {
            PlaceInfo(coordinate: RouteCoordinate(latitude: 25, longitude: 121), displayName: nil,
                      country: nil, countryCode: nil, administrativeArea: nil, locality: nil,
                      subLocality: nil, timeZoneIdentifier: nil, resolvedAt: now.addingTimeInterval(-age))
        }
        let small = PlaceInfoResolver.trimmed(["expired": entry(2592000), "current": entry(0)], now: now)
        #expect(small.count == 1)
        #expect(small["current"] != nil)
        let many = Dictionary(uniqueKeysWithValues: (0...500).map { (String($0), entry(Double($0))) })
        let trimmed = PlaceInfoResolver.trimmed(many, now: now)
        #expect(trimmed.count == 500)
        #expect(trimmed["500"] == nil)
        #expect(trimmed["0"] != nil)
    }

    @MainActor @Test func staleDiscoveryCannotPublish() {
        let current = UUID()
        #expect(BonjourRemotePairingDiscovery.acceptsResult(active: true, current: current, request: current))
        #expect(!BonjourRemotePairingDiscovery.acceptsResult(active: true, current: current, request: UUID()))
        #expect(!BonjourRemotePairingDiscovery.acceptsResult(active: false, current: current, request: current))
    }

    @Test func progressIsAlwaysPerLap() {
        func lap(_ distance: Double, _ mode: RoutePlaybackMode, _ state: PlaybackRunState, _ speed: Double = 18) -> LapProgress {
            LapProgress(distance: 5000, traveled: distance, speed: speed, mode: mode, state: state)
        }
        #expect(RouteSpeedPreset.allCases.map(\.rawValue) == [5, 9, 18.6, 40])
        #expect(lap(12400, .infiniteLoop, .running).meters == 2400)
        #expect(lap(12400, .finite(3), .paused).remaining == 520)
        #expect(lap(12400, .finite(3), .running, 36).remaining == 260)
        #expect(lap(15000, .finite(3), .completed).remaining == 0)
        #expect(lap(12, .once, .reconnecting).remaining == nil)
        #expect(lap(12, .once, .running, .nan).remaining == nil)
        #expect(lap(5000, .infiniteLoop, .running).meters == 0)
    }

    @Test func renewalRequiresEvidenceFromTheSameVersion() {
        let now = Date(timeIntervalSince1970: 100)
        let item = SelfRefreshPendingVerification(operationId: "test", beforeExpiration: now,
                                                  expectedVersion: "1", requestedAt: now)
        #expect(!item.confirmsRenewal(expiration: nil, version: "1"))
        #expect(!item.confirmsRenewal(expiration: now, version: "1"))
        #expect(!item.confirmsRenewal(expiration: now.addingTimeInterval(60), version: "2"))
        #expect(item.confirmsRenewal(expiration: now.addingTimeInterval(60), version: "1"))
    }

    @Test func expiryAndShortcutIdentity() throws {
        let now = Date(timeIntervalSince1970: 1)
        #expect(ExpiryWarning.evaluate(nil, now: now) == .unknown)
        #expect(ExpiryWarning.evaluate(now, now: now) == .expired)
        #expect(ExpiryWarning.evaluate(now.addingTimeInterval(43200), now: now) == .urgent)
        #expect(ExpiryWarning.evaluate(now.addingTimeInterval(43201), now: now) == .soon)
        #expect(ExpiryWarning.evaluate(now.addingTimeInterval(172800), now: now) == .soon)
        #expect(ExpiryWarning.evaluate(now.addingTimeInterval(172801), now: now) == .hidden)
        #expect(Set(OfficialShortcutCatalog.allCases.map(\.link)).count == 5)
        #expect(OfficialShortcutCatalog.runURL(" ") == nil)
        let name = "我的 & test+#?=1"
        let url = try #require(OfficialShortcutCatalog.runURL(name))
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "name", value: name)])
    }

    @MainActor @Test func reverseDuplicateAndExchange() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RouteLocationModel(persistence: RoutePersistenceStore(rootURL: root))
        let a = RouteCoordinate(latitude: 25, longitude: 121)
        let b = RouteCoordinate(latitude: 25.01, longitude: 121)
        let c = RouteCoordinate(latitude: 25.01, longitude: 121.01)
        model.replaceWaypoints([a,b,c])
        model.isClosedLoop = true
        model.reverseDraft()
        #expect(model.waypoints == [a,c,b])
        model.isClosedLoop = false
        model.reverseDraft()
        #expect(model.waypoints == [b,c,a])
        model.routeMode = .navigation
        model.reverseDraft()
        #expect(model.navigationGeometryNeedsRecalculation)
        #expect(model.geometry.coordinates.isEmpty)
        let route = SavedRoute(name: "<A&B>", waypoints: [a,b], resolvedGeometry: RouteGeometry(coordinates: [a,c,b,a]),
                               routeMode: .navigation, isClosedLoop: true, preferredSpeedKmh: 18.6,
                               playbackMode: .finite(3), lastUsedAt: .now)
        let data = try RouteExchange.json(route)
        let decoded = try RouteExchange.decode(data)
        let imported = try #require(decoded)
        #expect(imported.resolvedGeometry == route.resolvedGeometry)
        #expect(imported.waypoints == route.waypoints)
        #expect(imported.preferredSpeedKmh == route.preferredSpeedKmh)
        #expect(imported.playbackMode == .finite(3))
        #expect(!imported.differsFromPlayback(speed: 18.6, mode: .finite(3)))
        #expect(imported.differsFromPlayback(speed: 5, mode: .finite(3)))
        #expect(imported.differsFromPlayback(speed: 18.6, mode: .once))
        #expect(RouteExchange.gpx(route).contains("&lt;A&amp;B&gt;"))
        #expect(RouteExchange.gpx(route).components(separatedBy: "<trkpt ").count == 5)
        let saved = await model.saveIndependentCopy(route)
        let duplicate = await model.saveIndependentCopy(route)
        let copy = try #require(duplicate)
        #expect(copy.id != saved?.id && copy.name != saved?.name)
        #expect(copy.lastUsedAt == nil)
        #expect(model.savedRoutes.contains(copy))
        #expect(model.simulationMode == .idle)
    }
}
