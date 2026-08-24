import Foundation

struct AppVersion: Equatable, Sendable {
    static let current = AppVersion(infoDictionary: Bundle.main.infoDictionary ?? [:])

    let marketingVersion: String?
    let buildNumber: String?

    init(infoDictionary: [String: Any]) {
        marketingVersion = Self.normalizedString(
            infoDictionary["CFBundleShortVersionString"]
        )
        buildNumber = Self.normalizedString(infoDictionary["CFBundleVersion"])
    }

    var clientVersion: String {
        marketingVersion ?? "unknown"
    }

    var displayText: String {
        switch (marketingVersion, buildNumber) {
        case let (marketingVersion?, buildNumber?):
            return "版本 \(marketingVersion) (\(buildNumber))"
        case let (marketingVersion?, nil):
            return "版本 \(marketingVersion)"
        case (nil, _):
            return "版本未知"
        }
    }

    private static func normalizedString(_ value: Any?) -> String? {
        let rawValue: String?
        if let string = value as? String {
            rawValue = string
        } else if let number = value as? NSNumber {
            rawValue = number.stringValue
        } else {
            rawValue = nil
        }

        guard let normalized = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !normalized.isEmpty else {
            return nil
        }
        return normalized
    }
}
