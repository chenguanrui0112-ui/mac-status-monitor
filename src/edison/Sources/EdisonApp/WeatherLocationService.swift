import CoreLocation
import Foundation
import MapKit

enum WeatherLocationFailure: Error {
    case denied, unavailable
}

@MainActor
protocol WeatherLocating: AnyObject {
    var authorized: Bool { get }
    var authorizationChanged: ((Bool) -> Void)? { get set }
    func request(_ completion: @escaping (Result<WeatherLocation, WeatherLocationFailure>) -> Void)
    func cancel()
}

/// One location fix per request. Keep the manager only to observe changes to
/// system permissions, never to run continuous or background location updates.
@MainActor
final class WeatherLocationService: NSObject, WeatherLocating, @preconcurrency CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var geocoder: MKReverseGeocodingRequest?
    private var timeout: Task<Void, Never>?
    private var completion: ((Result<WeatherLocation, WeatherLocationFailure>) -> Void)?
    private var requestingFix = false
    private var lastAuthorization: CLAuthorizationStatus?
    var authorizationChanged: ((Bool) -> Void)?
    var authorized: Bool { manager?.authorizationStatus == .authorized }

    func request(_ completion: @escaping (Result<WeatherLocation, WeatherLocationFailure>) -> Void) {
        cancel()
        // Command-line tests and previews have no location usage description.
        guard Bundle.main.object(forInfoDictionaryKey: "NSLocationUsageDescription") != nil,
              Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil
        else { completion(.failure(.unavailable)); return }
        if manager == nil {
            let client = CLLocationManager()
            manager = client
            lastAuthorization = client.authorizationStatus
            client.desiredAccuracy = kCLLocationAccuracyKilometer
            client.delegate = self
        }
        guard let manager else { completion(.failure(.unavailable)); return }
        self.completion = completion
        switch manager.authorizationStatus {
        case .notDetermined:
            expire(after: 60, with: .failure(.unavailable))
            manager.requestWhenInUseAuthorization()
        case .authorized: requestFix(manager)
        default: finish(.failure(.denied))
        }
    }

    private func requestFix(_ manager: CLLocationManager) {
        guard completion != nil, !requestingFix, geocoder == nil else { return }
        requestingFix = true
        expire(after: 20, with: .failure(.unavailable))
        manager.requestLocation()
    }

    func cancel() {
        completion = nil
        timeout?.cancel()
        timeout = nil
        let shouldStop = requestingFix
        requestingFix = false
        if shouldStop { manager?.stopUpdatingLocation() }
        let request = geocoder
        geocoder = nil
        request?.cancel()
    }

    private func expire(after seconds: Int, with result: Result<WeatherLocation, WeatherLocationFailure>) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.finish(result)
        }
    }

    private func finish(_ result: Result<WeatherLocation, WeatherLocationFailure>) {
        let callback = completion
        cancel()
        callback?(result)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        guard status != lastAuthorization else { return }
        lastAuthorization = status
        if completion == nil {
            authorizationChanged?(authorized)
        } else if authorized {
            requestFix(manager)
        } else {
            finish(.failure(.denied))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard requestingFix else { return }
        finish(.failure((error as? CLError)?.code == .denied ? .denied : .unavailable))
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard requestingFix else { return }
        guard authorized else { finish(.failure(.denied)); return }
        guard let fix = locations.last, let point = Self.approximation(of: fix, now: Date())
        else { finish(.failure(.unavailable)); return }
        requestingFix = false
        let fallback = WeatherLocation(name: "当前位置", detail: "系统定位",
                                       latitude: point.coordinate.latitude, longitude: point.coordinate.longitude)
        // A failed or slow place-name lookup must not block a valid local forecast.
        guard let request = MKReverseGeocodingRequest(location: point) else { finish(.success(fallback)); return }
        geocoder = request
        request.preferredLocale = Locale(identifier: "zh-Hans")
        expire(after: 6, with: .success(fallback))
        request.getMapItems { [weak self, weak request] items, _ in
            guard let self, let request, self.geocoder === request else { return }
            guard self.authorized else { self.finish(.failure(.denied)); return }
            let item = items?.first
            let city = item?.addressRepresentations?.cityName
            let label = Self.placeName(city: city, address: item?.address?.fullAddress)
            let detail = city.flatMap { $0.isEmpty || $0 == label ? nil : $0 } ?? "系统定位"
            self.finish(.success(WeatherLocation(name: label, detail: detail, latitude: fallback.latitude,
                                                 longitude: fallback.longitude)))
        }
    }

    /// Round before passing the location to either MapKit or the weather service.
    nonisolated static func approximation(of fix: CLLocation, now: Date) -> CLLocation? {
        guard CLLocationCoordinate2DIsValid(fix.coordinate), (0...25_000).contains(fix.horizontalAccuracy),
              (-60...600).contains(now.timeIntervalSince(fix.timestamp)) else { return nil }
        return CLLocation(latitude: (fix.coordinate.latitude * 100).rounded() / 100,
                          longitude: (fix.coordinate.longitude * 100).rounded() / 100)
    }

    /// MapKit has no district field. Retain only the administrative name from
    /// Chinese addresses, never the street address or the returned point of interest.
    nonisolated static func placeName(city: String?, address: String?) -> String {
        let city = city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallback = city.isEmpty ? "当前位置" : city
        guard let address, !address.isEmpty else { return fallback }
        let compact = address.filter { !$0.isWhitespace && !"，,".contains($0) }
        var part = compact[...]
        if !city.isEmpty, let range = part.range(of: city) {
            part = part[range.upperBound...]
            if !city.hasSuffix("市"), part.hasPrefix("市") { part = part.dropFirst() }
        } else if let boundary = part.firstIndex(of: "市") {
            part = part[part.index(after: boundary)...]
        } else {
            return fallback
        }
        guard let end = part.firstIndex(where: { "区县旗區縣".contains($0) }) else { return fallback }
        let name = String(part[...end])
        guard (2...12).contains(name.count), name.unicodeScalars.allSatisfy({ (0x4E00...0x9FFF).contains($0.value) }),
              !["小区", "小區", "社区", "社區", "街道", "路", "巷", "弄"].contains(where: name.contains)
        else { return fallback }
        return name
    }
}
