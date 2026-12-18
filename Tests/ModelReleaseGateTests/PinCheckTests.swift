import Foundation
import Testing
@testable import ModelReleaseGate

private func utc(_ y: Int, _ m: Int, _ d: Int, hour: Int = 0) -> Date {
    var c = DateComponents()
    c.year = y; c.month = m; c.day = d; c.hour = hour
    c.timeZone = TimeZone(identifier: "UTC")
    return Calendar(identifier: .gregorian).date(from: c) ?? .distantPast
}

@Suite("PinCheck")
struct PinCheckTests {
    let opus45 = ModelPin(role: "pr-review-agent", modelID: "claude-opus-4-5-20251101",
                          lifecycle: .deprecated(retiresOn: utc(2027, 1, 22)))

    @Test func thirtyFiveDaysBeforeRetirementIsInsideA45DayWindow() {
        #expect(PinCheck.daysLeft(from: utc(2026, 12, 18), until: utc(2027, 1, 22)) == 35)
        #expect(PinCheck.status(of: opus45, asOf: utc(2026, 12, 18), warningWindowDays: 45) == .migrateNow(daysLeft: 35))
    }

    @Test func outsideTheWindowIsOnlyDeprecated() {
        #expect(PinCheck.status(of: opus45, asOf: utc(2026, 11, 23), warningWindowDays: 45) == .deprecated(daysLeft: 60))
    }

    @Test func windowBoundaryIsInclusive() {
        // 2026-12-08 -> 2027-01-22 is exactly 45 days.
        #expect(PinCheck.status(of: opus45, asOf: utc(2026, 12, 8), warningWindowDays: 45) == .migrateNow(daysLeft: 45))
        #expect(PinCheck.status(of: opus45, asOf: utc(2026, 12, 7), warningWindowDays: 45) == .deprecated(daysLeft: 46))
    }

    @Test func retirementDayAndAfterAreOverdueNotRetired() {
        // Only the provider's lifecycle says "retired"; a past date on a deprecated pin is overdue.
        #expect(PinCheck.status(of: opus45, asOf: utc(2027, 1, 22), warningWindowDays: 45) == .overdue)
        #expect(PinCheck.status(of: opus45, asOf: utc(2027, 3, 1), warningWindowDays: 45) == .overdue)
    }

    @Test func lastDayBeforeRetirementIsOneDayLeftAtAnyUTCHour() {
        // Hour 23 catches a local-calendar bug east of UTC, hour 1 catches one west of it.
        for hour in [1, 12, 23] {
            #expect(PinCheck.status(of: opus45, asOf: utc(2027, 1, 21, hour: hour), warningWindowDays: 45) == .migrateNow(daysLeft: 1))
        }
    }

    @Test func deprecatedWithoutADateMeansMigrateNow() {
        let pin = ModelPin(role: "r", modelID: "m", lifecycle: .deprecated(retiresOn: nil))
        #expect(PinCheck.status(of: pin, asOf: utc(2026, 12, 18), warningWindowDays: 45) == .migrateNow(daysLeft: nil))
    }

    @Test func retiredLifecycleIsRetiredWhateverTheDate() {
        let pin = ModelPin(role: "r", modelID: "m", lifecycle: .retired)
        #expect(PinCheck.status(of: pin, asOf: utc(2020, 1, 1), warningWindowDays: 45) == .retired)
    }

    @Test func activeWithoutAFloorStaysActive() {
        let pin = ModelPin(role: "r", modelID: "m", lifecycle: .active(notRetiredBefore: nil))
        #expect(PinCheck.status(of: pin, asOf: utc(2099, 1, 1), warningWindowDays: 45) == .active)
    }

    @Test func mapsModelsAPILifecycleFields() {
        #expect(Lifecycle(modelsAPILifecycle: "active", retiresAt: nil) == .active(notRetiredBefore: nil))
        #expect(Lifecycle(modelsAPILifecycle: "active", retiresAt: nil, notRetiredBefore: utc(2027, 9, 22))
                == .active(notRetiredBefore: utc(2027, 9, 22)))
        #expect(Lifecycle(modelsAPILifecycle: "deprecated", retiresAt: utc(2027, 1, 22)) == .deprecated(retiresOn: utc(2027, 1, 22)))
        #expect(Lifecycle(modelsAPILifecycle: "deprecated", retiresAt: nil) == .deprecated(retiresOn: nil))
        #expect(Lifecycle(modelsAPILifecycle: "retired", retiresAt: utc(2026, 11, 30)) == .retired)
        #expect(Lifecycle(modelsAPILifecycle: "sunsetting", retiresAt: nil) == nil)
    }

    @Test func activePinBeforeItsFloorIsActive() {
        let pin = ModelPin(role: "refactor-agent", modelID: "claude-opus-5-5",
                           lifecycle: .active(notRetiredBefore: utc(2027, 9, 22)))
        #expect(PinCheck.status(of: pin, asOf: utc(2026, 12, 18), warningWindowDays: 45) == .active)
    }

    @Test func activePinPastItsFloorDateAsksForARecheck() {
        let pin = ModelPin(role: "refactor-agent", modelID: "claude-opus-5-5",
                           lifecycle: .active(notRetiredBefore: utc(2027, 9, 22)))
        #expect(PinCheck.status(of: pin, asOf: utc(2027, 9, 21), warningWindowDays: 45) == .active)
        #expect(PinCheck.status(of: pin, asOf: utc(2027, 9, 22), warningWindowDays: 45) == .recheck)
    }

    @Test func negativeWindowIsTreatedAsZero() {
        #expect(PinCheck.status(of: opus45, asOf: utc(2027, 1, 21), warningWindowDays: -10) == .deprecated(daysLeft: 1))
    }

    @Test func pinsRoundTripThroughGateJSON() throws {
        let data = try GateJSON.encoder().encode([opus45])
        #expect(try GateJSON.decoder().decode([ModelPin].self, from: data) == [opus45])
    }

    @Test func decodesTheDocumentedPinShape() throws {
        let json = Data("""
        [{"role": "pr-review-agent", "modelID": "claude-opus-4-5-20251101",
          "lifecycle": {"deprecated": {"retiresOn": "2027-01-22T00:00:00Z"}}},
         {"role": "refactor-agent", "modelID": "claude-opus-5-5",
          "lifecycle": {"active": {"notRetiredBefore": "2027-09-22T00:00:00Z"}}}]
        """.utf8)
        let pins = try GateJSON.decoder().decode([ModelPin].self, from: json)
        #expect(pins.map(\.lifecycle) == [.deprecated(retiresOn: utc(2027, 1, 22)),
                                          .active(notRetiredBefore: utc(2027, 9, 22))])
    }

    @Test func encodesTheDocumentedPinShapes() throws {
        let cases: [(Lifecycle, String)] = [
            (.deprecated(retiresOn: utc(2027, 1, 22)), #"{"deprecated":{"retiresOn":"2027-01-22T00:00:00.000Z"}}"#),
            (.active(notRetiredBefore: utc(2027, 9, 22)), #"{"active":{"notRetiredBefore":"2027-09-22T00:00:00.000Z"}}"#),
            (.active(notRetiredBefore: nil), #"{"active":{}}"#),
            (.retired, #"{"retired":{}}"#),
        ]
        let encoder = GateJSON.encoder()
        encoder.outputFormatting = [.sortedKeys]
        for (lifecycle, expected) in cases {
            #expect(String(decoding: try encoder.encode(lifecycle), as: UTF8.self) == expected)
        }
    }

    @Test func decodesTheDocumentedShapesWithoutDates() throws {
        let json = Data("""
        [{"role": "a", "modelID": "m1", "lifecycle": {"retired": {}}},
         {"role": "b", "modelID": "m2", "lifecycle": {"active": {}}},
         {"role": "c", "modelID": "m3", "lifecycle": {"deprecated": {}}}]
        """.utf8)
        let pins = try GateJSON.decoder().decode([ModelPin].self, from: json)
        #expect(pins.map(\.lifecycle) == [.retired, .active(notRetiredBefore: nil), .deprecated(retiresOn: nil)])
    }
}
