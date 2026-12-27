import Foundation
import Testing
@testable import EdisonApp

struct PowerTransitionTests {
    private let now = Date(timeIntervalSinceReferenceDate: 818_735_000)

    private func make(age: Double = 0, plugged: Bool = false, current: Int = 0,
                      instant: Int = 0, input: Int = 8601, pack: Int = 0, load: Int = 8601,
                      sensor: Int? = nil, capacity: Int = 80, charging: Bool = false) throws -> BatteryReading {
        let fields: [String: Any] = [
            "CurrentCapacity": capacity, "Voltage": 12_420, "Amperage": current,
            "InstantAmperage": instant, "CycleCount": 39, "IsCharging": charging,
            "ExternalConnected": plugged, "PowerTelemetryData": [
                "BatteryPower": pack, "SystemPowerIn": input, "SystemLoad": load
            ]
        ]
        return try #require(BatteryService.reading(from: fields, at: now.addingTimeInterval(-age), livePower: sensor))
    }

    @Test func powerSourceChangesBeforeTheBatteryGauge() throws {
        let ac = try make(age: 15, plugged: true, sensor: 13000)
        let switching = try make(age: 10)
        let valid = try make(age: 5, current: -630, input: 0, pack: -7752, load: 7752)
        #expect(ac.consumptionWatts == 8.601)
        #expect(switching.consumptionWatts == nil)
        #expect(switching.powerSummary.contains("测量中"))
        #expect(try make(current: 1600).consumptionWatts == nil)
        #expect(try make(sensor: 0).consumptionWatts == nil)
        #expect(try make(sensor: 9044).consumptionWatts == 9.044)
        var smoother = BatterySmoother()
        _ = smoother.add(ac)
        _ = smoother.add(switching)
        let first = smoother.add(valid)
        #expect(first?.consumptionWatts == 7.752)
        #expect(first?.amperage == -630)
        let series = BatterySeries(history: [ac, switching, valid], measure: .watts, minutes: 15, end: now)
        #expect(series.points.map(\.value) == [8.601, 7.752])
        #expect(series.points.map(\.section) == [0, 1])
    }

    @Test func useLivePowerThenOnlyValidDischargeFallbacks() throws {
        let live = try make(input: 0, pack: -7752, load: 7752, sensor: 11817)
        #expect(live.consumptionWatts == 11.817)
        #expect(try make(input: 0, load: 9100).consumptionWatts == 9.1)
        #expect(try make(input: 0, pack: -7752, load: 0).consumptionWatts == 7.752)
        #expect(try make(current: -500).consumptionWatts == 6.21)
        #expect(try make(instant: -500).consumptionWatts == 6.21)
        let saved = try JSONEncoder().encode(live)
        #expect(try JSONDecoder().decode(BatteryReading.self, from: saved).consumptionWatts == 11.817)
        let old = try JSONEncoder().encode(make())
        #expect(try JSONDecoder().decode(BatteryReading.self, from: old).consumptionWatts == nil)
    }

    @Test func smoothingHonorsTheSourceBoundary() throws {
        var smoother = BatterySmoother()
        _ = smoother.add(try make(age: 10, plugged: true))
        let a = smoother.add(try make(age: 5, sensor: 9000))
        let b = smoother.add(try make(sensor: 12000))
        #expect(a?.consumptionWatts == 9)
        #expect(b?.consumptionWatts == 10.5)
        let ac = smoother.add(try make(plugged: true))
        #expect(ac?.consumptionWatts == 8.601)
    }

    @Test func fullChargeRequiresACAtTheTimeOfTheClick() throws {
        let battery = try make()
        let full = try make(plugged: true, capacity: 100)
        for reading in [battery, full, nil] {
            let result = FullChargeAction.request(sample: { reading }, policy: { .limited(80) }) { _ in
                Issue.record("Should not request charging")
                return .requested
            }
            #expect(result == .notAllowed)
        }
    }

    @Test func manualCeilingUsesItsOwnOneTimeActionEvenAtTheLimit() throws {
        let capped = try make(plugged: true, capacity: 80)
        let charging = try make(plugged: true, capacity: 58, charging: true)
        for reading in [capped, charging] {
            #expect(FullChargeAction.eligible(reading))
            var calls: [Bool] = []
            for limit in [80, 95, 100, 0] {
                let result = FullChargeAction.request(sample: { reading }, policy: {
                    ChargePolicy(limit: limit, temporary: false)
                }) {
                    calls.append($0)
                    return .requested
                }
                #expect(result == .requested)
            }
            #expect(calls == [true, true, false, false])
        }
    }

    @Test func unplugWhileReadingLimitDoesNotSendAnAction() throws {
        let connected = try make(plugged: true)
        let unplugged = try make()
        var sample = connected
        var sent = false
        let result = FullChargeAction.request(sample: { sample }, policy: {
            sample = unplugged
            return .limited(80)
        }, issue: { _ in sent = true; return .requested })
        #expect(!sent)
        #expect(result == .notAllowed)
    }

    @MainActor @Test func onlyExplicitRequestsAndNoCarryOverToTheNextConnection() async throws {
        let session = FullChargeSession()
        let capped = try make(plugged: true)
        session.observe(capped)
        #expect(session.phase == .idle && session.canRequest)
        await session.submit(for: try make(), request: { .failed })
        #expect(session.phase == .idle)
        await session.submit(for: capped, request: { .requested })
        #expect(session.phase == .submitted && !session.canRequest)
        await session.submit(for: capped, request: { .failed })
        #expect(session.phase == .submitted)
        session.observe(try make())
        session.observe(capped)
        #expect(session.phase == .idle && session.canRequest)
        await session.submit(for: capped, request: { .requested })
        session.observe(try make(plugged: true, capacity: 100))
        #expect(session.phase == .idle)
    }

    @MainActor @Test func failuresAllowExplicitRetryWithoutCallingASecondAction() async throws {
        let session = FullChargeSession()
        let capped = try make(plugged: true)
        var issued: [Bool] = []
        let denied = FullChargeAction.request(sample: { capped }, policy: { .limited(80) }) {
            issued.append($0)
            return .failed
        }
        #expect(issued == [true])
        await session.submit(for: capped, request: { .unavailable })
        #expect(session.phase == .unavailable && session.canRequest)
        await session.submit(for: capped, request: { denied })
        #expect(session.phase == .failed && session.canRequest)
        await session.submit(for: capped, request: { .requested })
        #expect(session.phase == .submitted)
    }

    @MainActor @Test func macOSConfirmsTheOverrideBeforeTheBatteryGaugeUpdates() async throws {
        let session = FullChargeSession()
        let capped = try make(plugged: true)
        await session.refreshPolicy { .limited(80) }
        #expect(session.policy == .limited(80) && session.canRequest)
        await session.submit(for: capped, request: { .requested })
        await session.refreshPolicy { ChargePolicy(limit: 100, temporary: true) }
        #expect(session.phase == .active && !session.canRequest)
        session.observe(try make(age: -60, plugged: true, capacity: 80, charging: false))
        await session.refreshPolicy { .unknown }
        #expect(session.phase == .active && !session.canRequest)
        session.observe(try make(age: -90, plugged: true, capacity: 81, charging: true))
        #expect(session.phase == .active)
        await session.refreshPolicy { .limited(80) }
        #expect(session.phase == .idle && session.canRequest)
    }

    @MainActor @Test func anExistingOverrideSurvivesReopeningWithoutExtendingIt() async throws {
        #expect(ChargePolicy(limit: 100, temporary: false) == .standard)
        #expect(ChargePolicy(limit: 0, temporary: true) == .unknown)
        #expect(ChargePolicy(limit: 80, temporary: true) == .limited(80))
        let session = FullChargeSession()
        let reading = try make(plugged: true, capacity: 84, charging: true)
        await session.refreshPolicy { .temporary }
        #expect(session.phase == .active && !session.canRequest)
        let result = FullChargeAction.request(sample: { reading }, policy: { .temporary }) { _ in
            Issue.record("An existing override should not be renewed")
            return .failed
        }
        #expect(result == .requested)
        session.observe(try make())
        #expect(session.phase == .idle && session.policy == .unknown)
    }

    @MainActor @Test func theVisibleControlReflectsTheChargePolicyAndTheGaugeSeparately() async throws {
        let session = FullChargeSession()
        let capped = try make(plugged: true)
        let finishing = try make(plugged: true, capacity: 100, charging: true)
        let full = try make(plugged: true, capacity: 100)
        let cappedButton = FullChargeButton(reading: capped, session: session)
        let finishingButton = FullChargeButton(reading: finishing, session: session)
        let fullButton = FullChargeButton(reading: full, session: session)
        #expect(try !FullChargeButton(reading: make(), session: session).enabled)
        await session.refreshPolicy { .limited(80) }
        #expect(cappedButton.enabled && cappedButton.presentation.title == "立即充满电")
        await session.submit(for: capped, request: { .requested })
        #expect(!cappedButton.enabled && cappedButton.presentation.title == "已请求充满")
        await session.refreshPolicy { .temporary }
        #expect(!cappedButton.enabled && cappedButton.presentation.title == "临时充至 100%")
        session.observe(finishing)
        #expect(finishing.sourceLabel == "即将充满")
        #expect(!finishingButton.enabled && finishingButton.presentation.title == "临时上限 100%")
        session.observe(full)
        #expect(full.sourceLabel == "电池已充满")
        #expect(!fullButton.enabled && fullButton.presentation.title == "临时上限 100%")
        await session.refreshPolicy { .limited(80) }
        #expect(session.phase == .idle && !fullButton.enabled)
    }

    @MainActor @Test func aManualCeilingStillInEffectDoesNotLockOutAnotherClick() async throws {
        let session = FullChargeSession()
        await session.submit(for: try make(plugged: true), request: { .requested })
        await session.refreshPolicy { .limited(80) }
        #expect(session.canRequest)
    }
}
