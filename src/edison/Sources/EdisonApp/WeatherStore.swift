import Combine
import Foundation
import OSLog

@MainActor
final class WeatherStore: ObservableObject {
    @Published private(set) var location: WeatherLocation
    @Published private(set) var snapshot: WeatherSnapshot?
    @Published private(set) var isRefreshing = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var usesCurrentLocation: Bool
    @Published private(set) var isLocating = false
    @Published private(set) var locationDenied = false

    private struct Cache: Codable {
        let location: WeatherLocation
        let forecast: Data?
        let manual: Bool?
    }

    private static let key = "desktopWeather.v1"
    private static let logger = Logger(subsystem: "com.edison.macstatus.monitor", category: "Weather")
    private var lastStatus: String?

    // Report transitions only. Never log coordinates, place names or responses.
    private func report(_ status: String) {
        guard status != lastStatus else { return }
        lastStatus = status
        Self.logger.notice("Weather widget: \(status, privacy: .public)")
    }
    private let defaults: UserDefaults
    private let now: () -> Date
    private let fetch: @Sendable (WeatherLocation) async throws -> Data
    private let locator: WeatherLocating?
    private var cached: Data?
    private var active = false
    private var nextRefresh = Date.distantPast
    private var locatedAt: Date?
    private var requestID = UUID()
    private var task: Task<Void, Never>?

    convenience init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.init(defaults: defaults, now: now, locator: WeatherLocationService(),
                  fetch: { try await WeatherProvider.forecast($0) })
    }

    // Injected tests and previews use a fixed city unless they supply a fake locator.
    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
         locator: WeatherLocating? = nil, fetch: @escaping @Sendable (WeatherLocation) async throws -> Data) {
        self.defaults = defaults
        self.now = now
        self.locator = locator
        self.fetch = fetch
        let cache = defaults.data(forKey: Self.key).flatMap { try? PropertyListDecoder().decode(Cache.self, from: $0) }
        // Previous releases used Binhu as the default and did not mark manual choices.
        let manual = cache.flatMap { value -> WeatherLocation? in
            guard value.location.isValid, value.manual ?? (value.location != .binhu) else { return nil }
            return value.location
        }
        let automatic = locator != nil && manual == nil
        usesCurrentLocation = automatic
        location = manual ?? (automatic ? .pending : .binhu)
        locator?.authorizationChanged = { [weak self] allowed in self?.authorizationChanged(allowed) }
        guard !automatic, let cache, cache.location == location else { return }
        if let data = cache.forecast, let value = WeatherProvider.snapshot(from: data, at: now()) {
            snapshot = value
            cached = data
            nextRefresh = value.updatedAt + 900
        }
    }

    deinit { task?.cancel() }

    func search(_ query: String) async throws -> [WeatherLocation] {
        try await WeatherProvider.search(query)
    }

    func select(_ location: WeatherLocation) {
        guard location.isValid, usesCurrentLocation || location != self.location else { return }
        reset()
        usesCurrentLocation = false
        self.location = location
        save()
        refresh()
    }

    func useCurrentLocation() {
        guard locator != nil else { return }
        if !usesCurrentLocation {
            reset()
            usesCurrentLocation = true
            location = .pending
            defaults.removeObject(forKey: Self.key)
        }
        nextRefresh = .distantPast
        locatedAt = nil
        refresh()
    }

    private func reset() {
        cancel()
        cached = nil
        snapshot = nil
        errorMessage = nil
        locationDenied = false
        locatedAt = nil
        nextRefresh = .distantPast
    }

    func setActive(_ active: Bool) {
        guard active != self.active else { return }
        self.active = active
        guard active else { cancel(); return }
        if usesCurrentLocation, location != .pending, locator?.authorized != true {
            reset()
            location = .pending
        }
        resume()
    }

    private func cancel() {
        requestID = UUID()
        locator?.cancel()
        task?.cancel()
        task = nil
        isRefreshing = false
        isLocating = false
    }

    private func resume() {
        let date = now()
        snapshot = cached.flatMap { WeatherProvider.snapshot(from: $0, at: date) }
        if let locatedAt {
            nextRefresh = min(nextRefresh, locatedAt + 1800)
            if date < locatedAt { nextRefresh = .distantPast }
        }
        let delay = nextRefresh.timeIntervalSince(date)
        // Avoid holding a future-dated cache after a wall-clock adjustment.
        if delay > 0, delay <= 900 {
            // A retry can fall a few minutes after midnight. Roll the cached
            // forecast over at the local hour even if the network stays down.
            let wake = min(delay, snapshot?.hourly.first?.date.timeIntervalSince(date) ?? delay)
            task = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(wake)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.resume()
            }
        } else {
            update(forceLocation: false)
        }
    }

    func refresh() {
        update(forceLocation: true)
    }

    private var needsLocation: Bool {
        guard let locatedAt else { return true }
        return !(0..<1800).contains(now().timeIntervalSince(locatedAt))
    }

    private func authorizationChanged(_ allowed: Bool) {
        guard usesCurrentLocation else { return }
        if !allowed {
            reset()
            location = .pending
            locationDenied = true
            errorMessage = "未允许定位，请开启定位或选择城市"
            report("location permission required")
        } else if !isRefreshing {
            locationDenied = false
            errorMessage = nil
            nextRefresh = .distantPast
            refresh()
        }
    }

    private func update(forceLocation: Bool) {
        guard active, !isRefreshing else { return }
        task?.cancel()
        isRefreshing = true
        if usesCurrentLocation, let locator, forceLocation || needsLocation || !locator.authorized {
            isLocating = true
            requestID = UUID()
            locator.request { [weak self, requestID] result in
                guard let self, self.requestID == requestID, self.active, self.isLocating else { return }
                self.isLocating = false
                switch result {
                case .success(let place) where place.isValid:
                    guard self.locator?.authorized == true else { self.authorizationChanged(false); return }
                    self.locationDenied = false
                    self.errorMessage = nil
                    if self.location.id != place.id {
                        self.cached = nil
                        self.snapshot = nil
                    }
                    self.location = place
                    self.locatedAt = self.now()
                    self.loadForecast()
                case .failure(.denied):
                    self.authorizationChanged(false)
                default:
                    self.isRefreshing = false
                    self.locatedAt = nil
                    self.errorMessage = "定位暂不可用，请重试或选择城市"
                    self.report("location unavailable")
                    self.nextRefresh = self.now() + 300
                    self.resume()
                }
            }
        } else {
            loadForecast()
        }
    }

    private func loadForecast() {
        task = Task { [weak self, fetch, location] in
            guard !Task.isCancelled else { return }
            if self?.usesCurrentLocation == true, self?.locator?.authorized != true {
                self?.authorizationChanged(false)
                return
            }
            let result = try? await fetch(location)
            guard !Task.isCancelled, let self, self.active, self.location == location else { return }
            if self.usesCurrentLocation, self.locator?.authorized != true {
                self.authorizationChanged(false)
                return
            }
            let date = self.now()
            if let result, let fresh = WeatherProvider.snapshot(from: result, at: date),
               date.timeIntervalSince(fresh.updatedAt) < 1800 {
                self.cached = result
                self.save()
                self.errorMessage = nil
                self.report(self.usesCurrentLocation ? "current location forecast ready" : "manual forecast ready")
                // The service publishes a current estimate every 15 minutes.
                self.nextRefresh = min(date + 900, max(date + 60, fresh.updatedAt + 900))
            } else {
                self.errorMessage = "天气更新失败"
                self.report("forecast unavailable")
                self.nextRefresh = date + 300
            }
            self.isRefreshing = false
            self.resume()
        }
    }

    private func save() {
        // Keep automatic locations and their forecast coordinates in memory only.
        guard !usesCurrentLocation else { return }
        let cache = Cache(location: location, forecast: cached, manual: true)
        if let data = try? PropertyListEncoder().encode(cache) { defaults.set(data, forKey: Self.key) }
    }
}
