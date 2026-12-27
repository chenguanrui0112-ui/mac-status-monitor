import CoreLocation
import Foundation
import Testing
@testable import EdisonApp

@Suite("Desktop weather")
struct WeatherProviderTests {
    private let evening = Date(timeIntervalSince1970: 1_798_290_000) // 21:00 in Shanghai

    private func forecast(start: Date? = nil, zone: String = "Asia/Shanghai", offset: Int = 28_800,
                          count: Int = 14, temperature: Double = -1.6) throws -> Data {
        let epoch = Int((start ?? evening).timeIntervalSince1970)
        let midnight = epoch - (epoch + offset) % 86_400
        let current: [String: Any] = [
            "time": epoch, "temperature_2m": temperature, "weather_code": 0, "is_day": 0
        ]
        let times: [Int] = (0..<14).map { epoch + $0 * 3600 }
        let temperatures: [Double] = (0..<count).map { Double($0) - 3.1 }
        let codes: [Int] = [3, 1, 2, 45, 61, 71, 95] + Array(repeating: 0, count: 7)
        let daylight: [Int] = Array(repeating: 0, count: 10) + Array(repeating: 1, count: 4)
        let hourly: [String: Any] = [
            "time": times, "temperature_2m": temperatures, "weather_code": codes, "is_day": daylight
        ]
        let daily: [String: Any] = [
            "time": [midnight, midnight + 86_400],
            "temperature_2m_max": [1.3, 8.7], "temperature_2m_min": [-2.8, -0.3]
        ]
        let json: [String: Any] = [
            "timezone": zone, "utc_offset_seconds": offset,
            "current": current, "hourly": hourly, "daily": daily
        ]
        return try JSONSerialization.data(withJSONObject: json)
    }

    @Test func sixFutureHoursUseTheSelectedCityAndRollOverAtMidnight() throws {
        let data = try forecast()
        let value = try #require(WeatherProvider.snapshot(from: data, at: evening + 134))
        #expect(value.current.hour == 21)
        #expect(value.current.temperature == -2)
        #expect(value.current.symbol == "moon.stars.fill")
        #expect(value.high == 1 && value.low == -3)
        #expect(value.hourly.map(\.hour) == [22, 23, 0, 1, 2, 3])
        #expect(value.hourly.map(\.condition) == ["晴间少云", "多云", "雾", "小雨", "小雪", "雷雨"])

        let afterMidnight = try #require(WeatherProvider.snapshot(from: data, at: evening + 3 * 3600))
        #expect(afterMidnight.current.hour == 0 && afterMidnight.current.temperature == 0)
        #expect(afterMidnight.high == 9 && afterMidnight.low == 0)
        #expect(afterMidnight.hourly.map(\.hour) == [1, 2, 3, 4, 5, 6])
        #expect(afterMidnight.updatedAt == evening)
    }

    @Test func repeatedLocalHoursRetainDistinctAbsoluteTimes() throws {
        let start = try Date("2025-11-02T07:00:00Z", strategy: .iso8601)
        let data = try forecast(start: start, zone: "America/Los_Angeles", offset: -25_200)
        let value = try #require(WeatherProvider.snapshot(from: data, at: start))
        #expect(value.hourly.map(\.hour) == [1, 1, 2, 3, 4, 5])
        #expect(Set(value.hourly.map(\.id)).count == 6)
    }

    @Test func malformedAndExpiredForecastsDoNotMasqueradeAsCurrentConditions() throws {
        let data = try forecast()
        #expect(WeatherProvider.snapshot(from: data, at: evening + 6 * 3600) == nil)
        #expect(WeatherProvider.snapshot(from: data, at: evening - 600) == nil)
        for invalid in [try forecast(count: 5), try forecast(temperature: 1.0e30), Data([0xff])] {
            #expect(WeatherProvider.snapshot(from: invalid, at: evening) == nil)
        }
        #expect(WeatherProvider.condition(code: 0, day: true).1 == "sun.max.fill")
        #expect(WeatherProvider.condition(code: 999, day: true).0 == "天气未知")
    }

    @Test func searchDisambiguatesNamesAndRemovesInvalidOrDuplicateCoordinates() async throws {
        let json = """
        {"results":[
          {"name":"北京","latitude":39.9,"longitude":116.4,"country":"中国","admin1":"北京市","admin2":"北京市"},
          {"name":"北京","latitude":39.9,"longitude":116.4},
          {"name":"北京","latitude":30,"longitude":108,"country":"中国","admin1":"重庆市"},
          {"name":"北京","latitude":31,"longitude":109,"country":"中国","admin1":"重庆市"},
          {"name":"北京","latitude":99,"longitude":0}
        ]}
        """
        let places = try WeatherProvider.locations(from: Data(json.utf8))
        #expect(places.count == 3)
        #expect(Set(places.map(\.detail)).count == 3)
        #expect(places.first?.detail == "中国 · 北京市")
        #expect(try await WeatherProvider.search("  无锡市滨湖区 ") == [.binhu])
        #expect(try await WeatherProvider.search(" ").isEmpty)
    }

    @MainActor
    @Test func visibleRefreshUsesCacheAndOfflineDataExpires() async throws {
        let suite = "edison.tests.weather.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let data = try forecast()
        var date = evening + 120
        let online = WeatherStore(defaults: defaults, now: { date }, fetch: { _ in data })
        online.refresh()
        #expect(!online.isRefreshing && online.snapshot == nil)
        online.setActive(true)
        try await wait { !online.isRefreshing }
        #expect(online.snapshot?.current.temperature == -2)
        online.setActive(false)

        let offline = WeatherStore(defaults: defaults, now: { date }, fetch: { _ in throw URLError(.notConnectedToInternet) })
        #expect(offline.snapshot == online.snapshot)
        offline.setActive(true)
        #expect(!offline.isRefreshing && offline.errorMessage == nil)
        offline.setActive(false)
        date = evening + 3 * 3600
        offline.setActive(true)
        try await wait { !offline.isRefreshing }
        #expect(offline.errorMessage != nil && offline.snapshot?.high == 9)
        offline.setActive(false)
        date = evening + 6 * 3600
        offline.setActive(true)
        try await wait { !offline.isRefreshing }
        #expect(offline.errorMessage != nil && offline.snapshot == nil)
        offline.setActive(false)
    }

    @MainActor
    @Test func changingCitiesCancelsOlderRequestsAndNeverMixesLocations() async throws {
        let suite = "edison.tests.weather.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = try forecast(), new = try forecast(temperature: 8)
        let city = WeatherLocation(name: "北京", detail: "中国", latitude: 39.9, longitude: 116.4)
        let pending = PendingRequest()
        let store = WeatherStore(defaults: defaults, now: { evening }, fetch: { place in
            place == .binhu ? await pending.response() : new
        })
        store.setActive(true)
        try await wait { await pending.waiting }
        store.select(city)
        try await wait { !store.isRefreshing }
        await pending.finish(old)
        await Task.yield()
        #expect(store.location == city && store.snapshot?.current.temperature == 8)
        store.setActive(false)
        store.select(.binhu)
        #expect(!store.isRefreshing && store.snapshot == nil)
        let restored = WeatherStore(defaults: defaults, now: { evening })
        #expect(restored.location == .binhu && restored.snapshot == nil)
    }

    @MainActor
    private func wait(until ready: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !(await ready()) {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private actor PendingRequest {
        private var continuation: CheckedContinuation<Data, Never>?
        var waiting: Bool { continuation != nil }
        func response() async -> Data { await withCheckedContinuation { continuation = $0 } }
        func finish(_ data: Data) {
            continuation?.resume(returning: data)
            continuation = nil
        }
    }

    @Test func usesDistrictNamesAndNeverFallsBackToStreetAddresses() {
        let name = WeatherLocationService.placeName
        #expect(name("杭州市", "中国浙江省杭州市西湖区示例路1号") == "西湖区")
        #expect(name("杭州", "浙江省 杭州市，西湖区 某街道") == "西湖区")
        #expect(name("北京市", "北京市海淀区某路1号") == "海淀区")
        #expect(name(nil, "浙江省杭州市桐庐县") == "桐庐县")
        #expect(name("呼和浩特市", "内蒙古自治区呼和浩特市新城区") == "新城区")
        #expect(name("杭州市", "杭州市某路某小区") == "杭州市")
        #expect(name("Paris", "3 Rue de Paris, France") == "Paris")
        #expect(name(nil, "1 Apple Park Way") == "当前位置")
        #expect(name(nil, nil) == "当前位置")
        #expect(!WeatherLocation.pending.isValid)
    }

    @Test func locationFixesAreRoundedAndOldOrUnreliableResultsAreRejected() throws {
        func fix(age: TimeInterval = 0, accuracy: Double = 1500) -> CLLocation? {
            let point = CLLocation(coordinate: .init(latitude: 31.56789, longitude: -120.01234), altitude: 12,
                                   horizontalAccuracy: accuracy, verticalAccuracy: 32, timestamp: evening - age)
            return WeatherLocationService.approximation(of: point, now: evening)
        }
        let point = try #require(fix())
        #expect(point.coordinate.latitude == 31.57)
        #expect(point.coordinate.longitude == -120.01)
        #expect(fix(age: 601) == nil)
        #expect(fix(accuracy: -1) == nil)
        #expect(fix(accuracy: 50_000) == nil)
    }

    @MainActor
    @Test func currentLocationOnlyRunsWhileVisibleAndNeverPersistsPosition() async throws {
        let suite = "edison.tests.location.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let locator = StubLocator()
        let place = WeatherLocation(name: "海淀区", detail: "北京市", latitude: 39.99, longitude: 116.31)
        let data = try forecast()
        var date = evening + 100
        let store = WeatherStore(defaults: defaults, now: { date }, locator: locator, fetch: { request in
            #expect(request == place)
            return data
        })
        store.refresh()
        #expect(store.usesCurrentLocation && store.location == .pending && locator.requests == 0)
        store.setActive(true)
        #expect(store.isLocating && store.isRefreshing && locator.requests == 1)
        let obsolete = try #require(locator.reply)
        store.setActive(false)
        #expect(locator.reply == nil && !store.isLocating)
        store.setActive(true)
        obsolete(.success(.binhu))
        #expect(store.location == .pending && store.isLocating)
        locator.reply?(.success(place))
        try await wait { !store.isRefreshing }
        #expect(store.location == place && store.snapshot != nil)
        #expect(defaults.data(forKey: "desktopWeather.v1") == nil)
        store.setActive(false)
        date += 900
        store.setActive(true)
        try await wait { !store.isRefreshing }
        #expect(locator.requests == 2)
        store.setActive(false)
        date += 900
        store.setActive(true)
        #expect(store.isLocating && locator.requests == 3)
        store.setActive(false)
    }

    @MainActor
    @Test func permissionChangesClearPrivateDataAndManualCityRemainsAvailable() async throws {
        let suite = "edison.tests.location.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let locator = StubLocator()
        let data = try forecast()
        let store = WeatherStore(defaults: defaults, now: { evening }, locator: locator, fetch: { _ in data })
        store.setActive(true)
        locator.reply?(.failure(.denied))
        #expect(store.locationDenied && store.snapshot == nil && !store.isRefreshing)
        locator.authorizationChanged?(true)
        locator.reply?(.success(.binhu))
        try await wait { !store.isRefreshing }
        #expect(store.snapshot != nil && !store.locationDenied)
        store.refresh()
        #expect(store.isLocating)
        let late = try #require(locator.reply)
        locator.authorized = false
        locator.authorizationChanged?(false)
        late(.success(.binhu))
        #expect(store.locationDenied && store.location == .pending && store.snapshot == nil)
        store.select(.binhu)
        try await wait { !store.isRefreshing }
        #expect(!store.usesCurrentLocation && !store.locationDenied && store.snapshot != nil)
        let fixed = WeatherStore(defaults: defaults, now: { evening }, locator: StubLocator(), fetch: { _ in data })
        #expect(fixed.location == .binhu && !fixed.usesCurrentLocation)
        store.setActive(false)
        store.useCurrentLocation()
        #expect(store.usesCurrentLocation && store.location == .pending && locator.reply == nil)
        #expect(defaults.data(forKey: "desktopWeather.v1") == nil)
    }

    @MainActor
    @Test func existingManualChoicesSurviveMigrationAndFailedFixesNeverQueryTheDefaultCity() throws {
        struct OldCache: Codable { let location: WeatherLocation; let forecast: Data }
        let suite = "edison.tests.location.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let other = WeatherLocation(name: "北京", detail: "中国", latitude: 39.9, longitude: 116.4)
        for place in [other, .binhu] {
            let record = try OldCache(location: place, forecast: forecast())
            defaults.set(try PropertyListEncoder().encode(record), forKey: "desktopWeather.v1")
            let locator = StubLocator()
            let store = WeatherStore(defaults: defaults, now: { evening }, locator: locator, fetch: { _ in
                Issue.record("An unlocated widget must not fetch a default city")
                throw URLError(.badURL)
            })
            store.setActive(true)
            if place == other {
                #expect(!store.usesCurrentLocation && store.location == other && store.snapshot != nil)
                #expect(locator.requests == 0)
            } else {
                #expect(store.usesCurrentLocation && store.location == .pending && store.snapshot == nil)
                locator.reply?(.failure(.unavailable))
                #expect(store.errorMessage != nil && !store.locationDenied && !store.isRefreshing)
                store.setActive(false)
                store.setActive(true)
                #expect(locator.requests == 1)
                store.refresh()
                #expect(locator.requests == 2)
            }
            store.setActive(false)
        }
    }

    @MainActor
    private final class StubLocator: WeatherLocating {
        var authorized = true
        var authorizationChanged: ((Bool) -> Void)?
        var requests = 0
        var reply: ((Result<WeatherLocation, WeatherLocationFailure>) -> Void)?

        func request(_ completion: @escaping (Result<WeatherLocation, WeatherLocationFailure>) -> Void) {
            requests += 1
            reply = completion
        }
        func cancel() { reply = nil }
    }
}
