import Foundation

/// The providers finish independently. Store only their last successful display data.
struct QuotaCache {
    let defaults: UserDefaults
    private func key(for tool: AIQuotaTool) -> String { "quota.\(tool.rawValue).v1" }
    private static let youTuKey = "quota.youTu.v1"

    func reading(for tool: AIQuotaTool) -> AIQuotaSnapshot? {
        guard let data = defaults.data(forKey: key(for: tool)),
              let value = try? PropertyListDecoder().decode(AIQuotaSnapshot.self, from: data),
              value.hasValidQuota else { return nil }
        return value
    }

    var youTu: YouTuQuotaSnapshot? {
        guard let data = defaults.data(forKey: Self.youTuKey),
              let value = try? PropertyListDecoder().decode(YouTuQuotaSnapshot.self, from: data),
              value.hasValidQuota else { return nil }
        return value
    }

    func save(_ value: AIQuotaSnapshot, for tool: AIQuotaTool) {
        guard value.hasValidQuota, value.message == nil,
              let data = try? PropertyListEncoder().encode(value) else { return }
        defaults.set(data, forKey: key(for: tool))
    }

    func clear(_ tool: AIQuotaTool) {
        defaults.removeObject(forKey: key(for: tool))
    }

    func save(_ value: YouTuQuotaSnapshot) {
        guard value.hasValidQuota, value.message == nil,
              let data = try? PropertyListEncoder().encode(value) else { return }
        defaults.set(data, forKey: Self.youTuKey)
    }
}
