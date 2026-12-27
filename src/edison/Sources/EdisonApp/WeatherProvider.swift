import Foundation

struct WeatherLocation: Identifiable, Hashable, Codable, Sendable {
    let name: String
    let detail: String
    let latitude: Double
    let longitude: Double
    var id: String { "\(latitude),\(longitude)" }
    var isValid: Bool {
        self != .pending && !name.isEmpty && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    // Display-only. Never use a default city or (0, 0) for a failed location request.
    static let pending = Self(name: "当前位置", detail: "跟随系统定位", latitude: 0, longitude: 0)

    // Public district coordinates, independent of the Mac's location services.
    // https://www.wxbh.gov.cn/zxzx/dqgk/index.shtml
    static let binhu = Self(name: "滨湖区", detail: "江苏 · 无锡市", latitude: 31.55, longitude: 120.2833)
}

struct WeatherReading: Identifiable, Equatable, Sendable {
    let date: Date
    let temperature: Int
    let condition: String
    let symbol: String
    let isDay: Bool
    let hour: Int
    var id: Date { date }
}

struct WeatherSnapshot: Equatable, Sendable {
    let current: WeatherReading
    let high: Int
    let low: Int
    let hourly: [WeatherReading]
    let updatedAt: Date
    let timeZone: TimeZone
}

/// Send the selected city's coordinates or a rounded weather grid point.
/// No cookies or disk-backed HTTP cache.
enum WeatherProvider {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    private static func request(_ endpoint: String, _ parameters: [String: String]) async throws -> Data {
        var parts = URLComponents(string: endpoint)
        parts?.queryItems = parameters.keys.sorted().map { URLQueryItem(name: $0, value: parameters[$0]) }
        guard let url = parts?.url else { throw URLError(.badURL) }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 256_000
        else { throw URLError(.badServerResponse) }
        return data
    }

    static func forecast(_ location: WeatherLocation) async throws -> Data {
        guard location.isValid else { throw URLError(.badURL) }
        let fields = "temperature_2m,weather_code,is_day"
        return try await request("https://api.open-meteo.com/v1/forecast", [
            "latitude": String(location.latitude), "longitude": String(location.longitude),
            "current": fields, "hourly": fields, "daily": "temperature_2m_max,temperature_2m_min",
            "temperature_unit": "celsius", "timezone": "auto", "timeformat": "unixtime", "forecast_days": "2"
        ])
    }

    static func search(_ query: String) async throws -> [WeatherLocation] {
        var name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...100).contains(name.count) else { return [] }
        if ["滨湖区", "无锡滨湖区", "无锡市滨湖区"].contains(name) { return [.binhu] }
        // GeoNames indexes many Chinese cities without their administrative suffix.
        if name.count > 2, let suffix = name.last, "市区县".contains(suffix) { name.removeLast() }
        let data = try await request("https://geocoding-api.open-meteo.com/v1/search", [
            "name": name, "language": "zh", "count": "8"
        ])
        return try locations(from: data)
    }

    static func locations(from data: Data) throws -> [WeatherLocation] {
        struct Results: Decodable {
            struct Place: Decodable {
                let name: String
                let latitude, longitude: Double
                let country, admin1, admin2, admin3, admin4: String?
            }
            let results: [Place]?
        }
        var ids = Set<String>()
        let results = try JSONDecoder().decode(Results.self, from: data).results ?? []
        let places = results.compactMap { place -> WeatherLocation? in
            var parts = [String]()
            for region in [place.country, place.admin1, place.admin2, place.admin3, place.admin4].compactMap({ $0 })
                where !region.isEmpty && region != place.name && !parts.contains(region) {
                parts.append(region)
            }
            let location = WeatherLocation(name: place.name, detail: parts.joined(separator: " · "),
                                           latitude: place.latitude, longitude: place.longitude)
            guard location.isValid, ids.insert(location.id).inserted else { return nil }
            return location
        }
        return places.map { place in
            guard place.detail.isEmpty || places.contains(where: {
                $0.id != place.id && $0.name == place.name && $0.detail == place.detail
            }) else { return place }
            let coordinate = String(format: "%.3f, %.3f", place.latitude, place.longitude)
            let detail = place.detail.isEmpty ? coordinate : "\(place.detail) · \(coordinate)"
            return WeatherLocation(name: place.name, detail: detail, latitude: place.latitude, longitude: place.longitude)
        }
    }

    // WMO weather interpretation codes at https://open-meteo.com/en/docs
    static func condition(code: Int, day: Bool) -> (String, String) {
        switch code {
        case 0: ("晴朗无云", day ? "sun.max.fill" : "moon.stars.fill")
        case 1: ("晴间少云", day ? "cloud.sun.fill" : "cloud.moon.fill")
        case 2: ("多云", day ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: ("阴", "cloud.fill")
        case 45, 48: ("雾", "cloud.fog.fill")
        case 51, 53, 55: ("毛毛雨", "cloud.drizzle.fill")
        case 56, 57, 66, 67: ("冻雨", "cloud.sleet.fill")
        case 61: ("小雨", "cloud.rain.fill")
        case 63: ("中雨", "cloud.rain.fill")
        case 65: ("大雨", "cloud.heavyrain.fill")
        case 71: ("小雪", "cloud.snow.fill")
        case 73: ("中雪", "cloud.snow.fill")
        case 75: ("大雪", "cloud.snow.fill")
        case 77: ("雪粒", "cloud.snow.fill")
        case 80, 81, 82: ("阵雨", day ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill")
        case 85, 86: ("阵雪", "cloud.snow.fill")
        case 95, 97: ("雷雨", "cloud.bolt.rain.fill")
        case 96, 99: ("雷雨伴冰雹", "cloud.hail.fill")
        default: ("天气未知", "questionmark.circle")
        }
    }

    private struct Forecast: Decodable {
        struct Current: Decodable {
            let time: Date
            let temperature_2m: Double
            let weather_code, is_day: Int
        }
        struct Hourly: Decodable {
            let time: [Date]
            let temperature_2m: [Double?]
            let weather_code, is_day: [Int?]
        }
        struct Daily: Decodable {
            let time: [Date]
            let temperature_2m_max, temperature_2m_min: [Double?]
        }
        let timezone: String
        let utc_offset_seconds: Int
        let current: Current
        let hourly: Hourly
        let daily: Daily
    }

    /// Rebuild the six-hour strip and local-day range from the cached response
    /// at each refresh. Never relabel yesterday's high/low as today's.
    static func snapshot(from data: Data, at now: Date) -> WeatherSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let report = try? decoder.decode(Forecast.self, from: data),
              (-300..<21_600).contains(now.timeIntervalSince(report.current.time)),
              (-64_800...64_800).contains(report.utc_offset_seconds),
              let zone = TimeZone(identifier: report.timezone) ?? TimeZone(secondsFromGMT: report.utc_offset_seconds)
        else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let daily = report.daily, hourly = report.hourly
        // Open-Meteo uses a fixed offset for daily boundaries, including across
        // DST changes. Compare the middle of each day in the city's time zone.
        guard daily.time.count == daily.temperature_2m_max.count,
              daily.time.count == daily.temperature_2m_min.count,
              let day = daily.time.firstIndex(where: { calendar.isDate($0 + 43_200, inSameDayAs: now) }),
              let high = daily.temperature_2m_max[day], let low = daily.temperature_2m_min[day],
              low >= -120, high <= 100, low <= high,
              hourly.time.count == hourly.temperature_2m.count, hourly.time.count == hourly.weather_code.count,
              hourly.time.count == hourly.is_day.count, let index = hourly.time.lastIndex(where: { $0 <= now }),
              now.timeIntervalSince(hourly.time[index]) < 3600, index + 6 < hourly.time.count
        else { return nil }

        func reading(_ time: Date, _ temperature: Double, _ code: Int, _ daylight: Int) -> WeatherReading? {
            guard (-120...100).contains(temperature), daylight == 0 || daylight == 1 else { return nil }
            let (label, symbol) = condition(code: code, day: daylight == 1)
            return WeatherReading(date: time, temperature: Int(temperature.rounded()), condition: label,
                                  symbol: symbol, isDay: daylight == 1, hour: calendar.component(.hour, from: time))
        }
        func atHour(_ i: Int) -> WeatherReading? {
            guard let temperature = hourly.temperature_2m[i], let code = hourly.weather_code[i],
                  let daylight = hourly.is_day[i], hourly.time[i] == hourly.time[index] + Double(i - index) * 3600
            else { return nil }
            return reading(hourly.time[i], temperature, code, daylight)
        }
        let current = report.current
        let latest = current.time >= hourly.time[index]
            ? reading(current.time, current.temperature_2m, current.weather_code, current.is_day)
            : atHour(index)
        let hours = ((index + 1)...(index + 6)).compactMap(atHour)
        guard let latest, hours.count == 6 else { return nil }
        return WeatherSnapshot(current: latest, high: Int(high.rounded()), low: Int(low.rounded()),
                               hourly: hours, updatedAt: current.time, timeZone: zone)
    }
}
