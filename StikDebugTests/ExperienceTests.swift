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

    @Test func unlimitedDefaultsAndExplicitRefreshPolicy() throws {
        let name = UUID().uuidString
        let settings = try #require(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        let initial = PlaceCachePolicy(defaults: settings)
        #expect(initial.megabytes == 0)
        #expect(initial.days == 0)
        #expect(!initial.needsRefresh(.distantPast, now: .now))
        settings.set(180, forKey: PlaceCachePolicy.intervalKey)
        settings.set(50, forKey: PlaceCachePolicy.limitKey)
        let configured = PlaceCachePolicy(defaults: settings)
        let now = Date()
        #expect(configured.megabytes == 50)
        #expect(configured.needsRefresh(now.addingTimeInterval(-180 * 86400), now: now))
        #expect(!configured.needsRefresh(now.addingTimeInterval(-179 * 86400), now: now))
    }

    private func place(_ label: String, date: Date) -> PlaceInfo {
        PlaceInfo(coordinate: RouteCoordinate(latitude: 25, longitude: 121), displayName: label,
                  country: nil, countryCode: nil, administrativeArea: nil, locality: nil,
                  subLocality: nil, timeZoneIdentifier: "Asia/Taipei", resolvedAt: date)
    }

    @Test func migrationSurvivesRelaunchAndCleanupNeverResurrects() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacy = directory.appendingPathComponent("place-info.json")
        let now = Date()
        let old = place("Old", date: now.addingTimeInterval(-400 * 86400))
        let data = try JSONEncoder().encode(["a": old, "b": old])
        try data.write(to: legacy)
        let cutoff = now.addingTimeInterval(-90 * 86400)
        do {
            let db = try PlaceCacheDatabase(directory: directory, maxBytes: 0)
            #expect(!FileManager.default.fileExists(atPath: legacy.path))
            let hit = try db.lookup("a", now: now)
            #expect(hit?.value == old)
            let stats = try db.stats(before: cutoff)
            #expect(stats.count == 2 && stats.removable == 1)
            #expect(stats.bytes > 0 && stats.estimatedBytes > 0)
            try db.clear(before: cutoff)
        }
        try data.write(to: legacy)
        let reopened = try PlaceCacheDatabase(directory: directory, maxBytes: 0)
        let remaining = try reopened.stats(before: cutoff)
        #expect(remaining.count == 1)
        #expect(try reopened.lookup("b", now: now) == nil)
        try reopened.clear(before: nil)
        let cleared = try reopened.stats(before: cutoff)
        #expect(cleared.count == 0)
    }

    @Test func unlimitedBeyond500ThenTrimPreservesPreferredAndRecent() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let now = Date()
        let records = Dictionary(uniqueKeysWithValues: (0...520).map { i in
            (String(i), place(String(repeating: "x", count: 400), date: now.addingTimeInterval(Double(-i))))
        })
        try JSONEncoder().encode(records).write(to: directory.appendingPathComponent("place-info.json"))
        let db = try PlaceCacheDatabase(directory: directory, maxBytes: 0, protectedKeys: ["520"])
        let before = try db.stats(before: now)
        #expect(before.count == 521)
        try db.setLimit(before.bytes / 2)
        let after = try db.stats(before: now)
        #expect(after.bytes <= before.bytes / 2)
        #expect(try db.lookup("520", now: now) != nil)
        #expect(try db.lookup("0", now: now) != nil)
        #expect(try db.lookup("519", now: now) == nil)
    }

    @Test func staleDataReturnsImmediatelyAndFailureKeepsOldValue() async throws {
        for fail in [true, false] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let old = place("Old", date: Date(timeIntervalSince1970: 100))
            try JSONEncoder().encode(["250000:1210000": old]).write(to: directory.appendingPathComponent("place-info.json"))
            let client = CacheTestClient(fails: fail)
            let resolver = PlaceInfoResolver(cacheURL: directory, geocoder: client)
            try await resolver.markForRefresh()
            let immediate = await resolver.resolve(old.coordinate, debounceNanoseconds: 0)
            #expect(immediate == old)
            _ = await resolver.pendingResult(for: old.coordinate)
            let stored = await resolver.cached(old.coordinate)
            #expect(stored?.displayName == (fail ? "Old" : "New"))
            #expect(await client.calls == 1)
        }
    }

    @Test func cleanupBlocksLateWrite() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = CacheTestClient(fails: false, blocked: true)
        let resolver = PlaceInfoResolver(cacheURL: directory, geocoder: client)
        let coordinate = RouteCoordinate(latitude: 25, longitude: 121)
        let pending = Task { await resolver.resolve(coordinate, debounceNanoseconds: 0) }
        for await _ in client.started { break }
        try await resolver.clearCache(before: nil)
        await client.release()
        _ = await pending.value
        #expect(await resolver.cached(coordinate) == nil)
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

private actor CacheTestClient: PlaceGeocodingClient {
    let fails: Bool
    let blocked: Bool
    private(set) var calls = 0
    nonisolated let started: AsyncStream<Bool>
    private let signal: AsyncStream<Bool>.Continuation
    private var gate: CheckedContinuation<Void, Never>?

    init(fails: Bool, blocked: Bool = false) {
        self.fails = fails
        self.blocked = blocked
        let pair = AsyncStream<Bool>.makeStream()
        started = pair.stream
        signal = pair.continuation
    }

    func release() { gate?.resume(); gate = nil }

    func reverseGeocode(_ coordinate: RouteCoordinate) async throws -> PlaceGeocodingResult? {
        calls += 1
        if blocked {
            await withCheckedContinuation { continuation in
                gate = continuation
                signal.yield(true)
            }
        }
        if fails { return nil }
        return PlaceGeocodingResult(displayName: "New", country: nil, countryCode: nil,
                                    administrativeArea: nil, locality: nil, subLocality: nil,
                                    timeZoneIdentifier: "Asia/Taipei")
    }
}
