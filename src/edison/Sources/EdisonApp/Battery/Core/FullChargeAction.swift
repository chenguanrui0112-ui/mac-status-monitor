import ChargingSupport
import Combine
import Foundation

enum ChargePolicy: Equatable {
    case unknown, standard, limited(Int), temporary

    static func current() -> Self {
        let policy = EdisonReadChargePolicy()
        return Self(limit: Int(policy.limit), temporary: policy.temporarilyDisabled.boolValue)
    }

    init(limit: Int, temporary: Bool) {
        switch limit {
        case 1..<100: self = .limited(limit)
        case 100: self = temporary ? .temporary : .standard
        default: self = .unknown
        }
    }
}

enum FullChargeAction {
    static func eligible(_ reading: BatteryReading?) -> Bool {
        guard let reading else { return false }
        return reading.externalConnected && reading.socPercent < 100
    }

    // The optimized-charging UI's override flag can be false even when a
    // manual 80% ceiling is active. Ask macOS directly on the user's click.
    static func request(
        sample: () -> BatteryReading? = { BatteryService.sample() },
        policy: () -> ChargePolicy = ChargePolicy.current,
        issue: (Bool) -> EdisonChargeResult = { EdisonRequestFullCharge($0) }
    ) -> EdisonChargeResult {
        guard eligible(sample()) else { return .notAllowed }
        let current = policy()
        // The system service can take time to respond. Recheck for an unplug.
        guard eligible(sample()) else { return .notAllowed }
        switch current {
        case .temporary: return .requested // Already allowed. Don't extend or reissue it.
        case .limited: return issue(true)
        case .standard, .unknown: return issue(false)
        }
    }
}

/// Keeps feedback across panel navigation. No queued actions or automatic retries.
@MainActor
final class FullChargeSession: ObservableObject {
    enum Phase: Equatable {
        case idle, requesting, submitted, active, failed, unavailable
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var policy: ChargePolicy = .unknown
    private var requestID: UUID?

    var canRequest: Bool {
        switch phase {
        case .idle, .failed, .unavailable: true
        case .requesting, .submitted, .active: false
        }
    }

    func observe(_ reading: BatteryReading?) {
        guard let reading, !FullChargeAction.eligible(reading) else { return }
        // At 100% the gauge may still say "finishing". Only the system policy
        // tells us whether a temporary override remains in force on AC.
        if reading.externalConnected, phase == .active { return }
        requestID = nil
        if phase != .idle { phase = .idle }
        if policy != .unknown { policy = .unknown }
    }

    // Called only while the detail panel is visible. macOS can confirm the
    // override well before the battery gauge reports a positive current.
    func refreshPolicy(read: @escaping @Sendable () -> ChargePolicy = { .current() }) async {
        guard requestID == nil else { return }
        let previous = phase
        let current = await Task.detached(priority: .utility, operation: read).value
        guard !Task.isCancelled, previous == phase, current != .unknown else { return }
        if policy != current { policy = current }
        if current == .temporary {
            if phase != .active { phase = .active }
        } else if phase == .active {
            phase = .idle
        } else if phase == .submitted, case .limited = current {
            // A manual ceiling is still in effect. Leave a retry available.
            phase = .idle
        }
    }

    func submit(
        for reading: BatteryReading,
        request: @escaping @Sendable () -> EdisonChargeResult = { FullChargeAction.request() }
    ) async {
        guard canRequest, FullChargeAction.eligible(reading) else { return }
        let id = UUID()
        requestID = id
        phase = .requesting
        let result = await Task.detached(priority: .userInitiated, operation: request).value
        guard requestID == id else { return }
        requestID = nil
        switch result {
        case .requested: phase = .submitted
        case .notAllowed: phase = .idle
        case .unavailable: phase = .unavailable
        default: phase = .failed
        }
    }
}
