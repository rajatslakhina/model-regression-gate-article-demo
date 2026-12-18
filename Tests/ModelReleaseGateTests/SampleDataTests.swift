import Foundation
import Testing
import ModelReleaseGate
import ModelReleaseGateSamples

/// Pins every sample-data number the article, README and screenshots quote.
@Suite("Published sample numbers")
struct SampleDataTests {
    private func total(_ r: EvalReport) -> (passes: Int, trials: Int) {
        (r.results.reduce(0) { $0 + $1.passes }, r.results.reduce(0) { $0 + $1.trials })
    }

    @Test func pinsScreenOn18December() {
        let asOf = SampleData.utc(2026, 12, 18)
        let statuses = SampleData.pins.map {
            PinCheck.status(of: $0, asOf: asOf, warningWindowDays: SampleData.warningWindowDays)
        }
        #expect(statuses == [.active, .migrateNow(daysLeft: 35), .retired])
    }

    @Test func migrationHoldsOnOneTaskWhileTheTotalRises() {
        let before = total(SampleData.migrationBaseline), after = total(SampleData.migrationCandidate)
        #expect(before.passes == 24 && before.trials == 30)
        #expect(after.passes == 27 && after.trials == 30)
        let out = RegressionGate.compare(baseline: SampleData.migrationBaseline,
                                         candidate: SampleData.migrationCandidate, policy: SampleData.policy)
        #expect(out.kind == .migration)
        #expect(out.verdict == .hold([.regressed(taskID: "spm-module-split",
                                                 baseline: TaskResult(taskID: "spm-module-split", trials: 5, passes: 5),
                                                 candidate: TaskResult(taskID: "spm-module-split", trials: 5, passes: 2))]))
        // Four improve, one ties, one loses.
        let pairs = zip(SampleData.migrationBaseline.results, SampleData.migrationCandidate.results)
        #expect(pairs.filter { $0.1.passes > $0.0.passes }.count == 4)
        #expect(pairs.filter { $0.1.passes == $0.0.passes }.count == 1)
    }

    @Test func driftHoldsOnSwift6SendableFix() {
        let out = RegressionGate.compare(baseline: SampleData.driftApprovedBaseline,
                                         candidate: SampleData.driftTonight, policy: SampleData.policy)
        #expect(out.kind == .drift)
        #expect(out.metadataChanges.isEmpty)
        #expect(SampleData.driftTonight.metadata?.isEmpty == false)
        // The drift screen compares tonight with an older approved baseline, not last night.
        #expect(SampleData.driftApprovedBaseline.runAt == SampleData.utc(2026, 12, 1))
        #expect(SampleData.driftTonight.runAt == SampleData.utc(2026, 12, 15))
        #expect(out.verdict == .hold([.regressed(taskID: "swift6-sendable-fix",
                                                 baseline: TaskResult(taskID: "swift6-sendable-fix", trials: 5, passes: 4),
                                                 candidate: TaskResult(taskID: "swift6-sendable-fix", trials: 5, passes: 1))]))
    }
}
