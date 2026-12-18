import Foundation
import Testing
@testable import ModelReleaseGate

private func report(_ model: String, suite: String = "golden-v3", runAt: Date = Date(timeIntervalSince1970: 0),
                    _ results: [(String, Int, Int)]) -> EvalReport {
    EvalReport(modelID: model, suiteVersion: suite, runAt: runAt,
               results: results.map { TaskResult(taskID: $0.0, trials: $0.1, passes: $0.2) })
}

private let policy = GatePolicy(maxDropPercentagePoints: 20, minTrials: 5)

@Suite("RegressionGate")
struct RegressionGateTests {
    @Test func equalResultsPromote() {
        let r = report("model-current", [("a", 5, 5), ("b", 5, 3)])
        let out = RegressionGate.compare(baseline: r, candidate: r, policy: policy)
        #expect(out.verdict == .promote)
        #expect(out.kind == .drift)
    }

    @Test func dropExactlyAtToleranceStillPromotes() {
        let out = RegressionGate.compare(baseline: report("m1", [("a", 5, 5)]),
                                         candidate: report("m2", [("a", 5, 4)]), policy: policy)
        #expect(out.verdict == .promote)
        #expect(out.kind == .migration)
    }

    @Test func dropPastToleranceHoldsAndNamesTheTask() {
        let base = report("m1", [("a", 5, 5), ("b", 5, 5)])
        let cand = report("m2", [("a", 5, 5), ("b", 5, 3)])
        let out = RegressionGate.compare(baseline: base, candidate: cand, policy: policy)
        #expect(out.verdict == .hold([.regressed(taskID: "b",
                                                 baseline: TaskResult(taskID: "b", trials: 5, passes: 5),
                                                 candidate: TaskResult(taskID: "b", trials: 5, passes: 3))]))
    }

    @Test func improvementsElsewhereDoNotHideOneRegression() {
        let base = report("m1", [("a", 5, 1), ("b", 5, 1), ("c", 5, 5)])
        let cand = report("m2", [("a", 5, 5), ("b", 5, 5), ("c", 5, 2)])
        #expect(RegressionGate.compare(baseline: base, candidate: cand, policy: policy).verdict
                == .hold([.regressed(taskID: "c",
                                     baseline: TaskResult(taskID: "c", trials: 5, passes: 5),
                                     candidate: TaskResult(taskID: "c", trials: 5, passes: 2))]))
    }

    @Test func multipleFindingsComeBackInBaselineOrder() {
        let base = report("m1", [("a", 5, 5), ("b", 5, 5), ("c", 5, 5)])
        let cand = report("m2", [("c", 5, 1), ("a", 2, 2)])
        #expect(RegressionGate.compare(baseline: base, candidate: cand, policy: policy).verdict == .hold([
            .insufficientTrials(taskID: "a", trials: 2, required: 5),
            .missingInCandidate(taskID: "b"),
            .regressed(taskID: "c", baseline: TaskResult(taskID: "c", trials: 5, passes: 5),
                       candidate: TaskResult(taskID: "c", trials: 5, passes: 1)),
        ]))
    }

    @Test func comparesRatesNotRawCountsWhenTrialCountsDiffer() {
        // 8/10 = 80% vs 5/5 = 100%: a 20-point drop, allowed. 7/10 = 70%: a 30-point drop, held.
        let base = report("m1", [("a", 5, 5)])
        #expect(RegressionGate.compare(baseline: base, candidate: report("m2", [("a", 10, 8)]), policy: policy).verdict == .promote)
        if case .hold = RegressionGate.compare(baseline: base, candidate: report("m2", [("a", 10, 7)]), policy: policy).verdict {} else {
            Issue.record("expected hold for 7/10")
        }
    }

    @Test func missingTaskHolds() {
        let out = RegressionGate.compare(baseline: report("m1", [("a", 5, 5), ("b", 5, 5)]),
                                         candidate: report("m2", [("a", 5, 5)]), policy: policy)
        #expect(out.verdict == .hold([.missingInCandidate(taskID: "b")]))
    }

    @Test func tooFewTrialsHoldsInsteadOfGuessing() {
        let out = RegressionGate.compare(baseline: report("m1", [("a", 5, 5)]),
                                         candidate: report("m2", [("a", 2, 2)]), policy: policy)
        #expect(out.verdict == .hold([.insufficientTrials(taskID: "a", trials: 2, required: 5)]))
    }

    @Test func tooFewBaselineTrialsAlsoHolds() {
        let out = RegressionGate.compare(baseline: report("m1", [("a", 2, 2)]),
                                         candidate: report("m2", [("a", 5, 5)]), policy: policy)
        #expect(out.verdict == .hold([.insufficientTrials(taskID: "a", trials: 2, required: 5)]))
    }

    @Test func extraCandidateTasksAreIgnored() {
        let out = RegressionGate.compare(baseline: report("m1", [("a", 5, 5)]),
                                         candidate: report("m2", [("a", 5, 5), ("new", 5, 0)]), policy: policy)
        #expect(out.verdict == .promote)
    }

    @Test func sameIDWithARegressionIsDrift() {
        let out = RegressionGate.compare(baseline: report("model-current", [("a", 5, 5)]),
                                         candidate: report("model-current", [("a", 5, 2)]), policy: policy)
        #expect(out.kind == .drift)
        if case .hold = out.verdict {} else { Issue.record("expected hold") }
    }

    @Test func differentSuiteVersionsAreIncomparable() {
        let out = RegressionGate.compare(baseline: report("m1", suite: "golden-v3", [("a", 5, 5)]),
                                         candidate: report("m2", suite: "golden-v4", [("a", 5, 5)]), policy: policy)
        #expect(out.verdict == .incomparable(.suiteVersionMismatch(baseline: "golden-v3", candidate: "golden-v4")))
    }

    @Test(arguments: [(5, 6), (5, -1), (0, 0), (RegressionGate.maxTrials + 1, 0)])
    func invalidCountsAreIncomparableOnEitherSide(trials: Int, passes: Int) {
        let good = report("m", [("a", 5, 5)])
        let bad = report("m", [("a", trials, passes)])
        #expect(RegressionGate.compare(baseline: good, candidate: bad, policy: policy).verdict
                == .incomparable(.invalidCounts(side: .candidate, taskID: "a", trials: trials, passes: passes)))
        #expect(RegressionGate.compare(baseline: bad, candidate: good, policy: policy).verdict
                == .incomparable(.invalidCounts(side: .baseline, taskID: "a", trials: trials, passes: passes)))
    }

    @Test func duplicateTaskIDsAreIncomparableOnEitherSide() {
        let good = report("m", [("a", 5, 5)])
        let dup = report("m", [("a", 5, 5), ("a", 5, 1)])
        #expect(RegressionGate.compare(baseline: dup, candidate: good, policy: policy).verdict
                == .incomparable(.duplicateTask(side: .baseline, taskID: "a")))
        #expect(RegressionGate.compare(baseline: good, candidate: dup, policy: policy).verdict
                == .incomparable(.duplicateTask(side: .candidate, taskID: "a")))
    }

    @Test func maximumTrialCountsDoNotOverflow() {
        let n = RegressionGate.maxTrials
        let out = RegressionGate.compare(baseline: report("m1", [("a", n, n)]),
                                         candidate: report("m2", [("a", n, 0)]), policy: policy)
        if case .hold = out.verdict {} else { Issue.record("expected hold") }
        #expect(RegressionGate.compare(baseline: report("m1", [("a", n, n)]),
                                       candidate: report("m2", [("a", n, n)]), policy: policy).verdict == .promote)
    }

    @Test func migrationRunsOnTheSameNightCompareInEitherOrder() {
        let current = report("model-current", runAt: Date(timeIntervalSince1970: 100), [("a", 5, 5)])
        let candidate = report("model-candidate", runAt: Date(timeIntervalSince1970: 40), [("a", 5, 5)])
        #expect(RegressionGate.compare(baseline: current, candidate: candidate, policy: policy).verdict == .promote)
    }

    @Test func driftRunOlderThanItsBaselineIsIncomparable() {
        let out = RegressionGate.compare(baseline: report("m", runAt: Date(timeIntervalSince1970: 100), [("a", 5, 5)]),
                                         candidate: report("m", runAt: Date(timeIntervalSince1970: 50), [("a", 5, 5)]),
                                         policy: policy)
        #expect(out.verdict == .incomparable(.candidateOlderThanBaseline))
    }

    @Test func aRollingBaselineMissesASlowSlideThatAnApprovedBaselineCatches() {
        // 5/5 -> 4/5 -> 3/5 -> 2/5: each night is a tolerated 20-point step against last night.
        let nights = [5, 4, 3, 2].enumerated().map { i, p in
            report("m", runAt: Date(timeIntervalSince1970: Double(i) * 86_400), [("a", 5, p)])
        }
        for (last, tonight) in zip(nights, nights.dropFirst()) {
            #expect(RegressionGate.compare(baseline: last, candidate: tonight, policy: policy).verdict == .promote)
        }
        guard let approved = nights.first, let latest = nights.last else { Issue.record("no nights"); return }
        if case .hold = RegressionGate.compare(baseline: approved, candidate: latest, policy: policy).verdict {} else {
            Issue.record("approved baseline should catch the slide")
        }
    }

    @Test func emptyBaselineIsIncomparableNotAPromote() {
        let out = RegressionGate.compare(baseline: report("m1", []), candidate: report("m2", [("a", 5, 5)]), policy: policy)
        #expect(out.verdict == .incomparable(.emptyBaseline))
    }

    @Test func policyClampsOutOfRangeValues() {
        let p = GatePolicy(maxDropPercentagePoints: 250, minTrials: 0)
        #expect(p.maxDropPercentagePoints == 100)
        #expect(p.minTrials == 1)
        #expect(GatePolicy(maxDropPercentagePoints: -5, minTrials: 5).maxDropPercentagePoints == 0)
    }

    @Test func zeroToleranceHoldsOnAnyDrop() {
        let strict = GatePolicy(maxDropPercentagePoints: 0, minTrials: 5)
        if case .hold = RegressionGate.compare(baseline: report("m1", [("a", 5, 5)]),
                                               candidate: report("m2", [("a", 5, 4)]), policy: strict).verdict {} else {
            Issue.record("expected hold")
        }
    }

    @Test func reportsRoundTripThroughJSON() throws {
        let r = report("model-current", [("a", 5, 4)])
        #expect(try EvalReport.decodeJSON(from: r.encodedJSON()) == r)
    }

    @Test func millisecondDatesSurviveARoundTrip() throws {
        let r = report("m", runAt: Date(timeIntervalSince1970: 1_797_206_400.25), [("a", 5, 4)])
        #expect(try EvalReport.decodeJSON(from: r.encodedJSON()) == r)
        #expect(String(decoding: try r.encodedJSON(), as: UTF8.self).contains("2026-12-14T00:00:00.250Z"))
    }

    @Test func decodesTheDocumentedJSONShape() throws {
        let json = Data("""
        {"modelID": "model-current", "suiteVersion": "golden-v3", "runAt": "2026-12-14T00:00:00Z",
         "results": [{"taskID": "spm-module-split", "trials": 5, "passes": 2}]}
        """.utf8)
        let r = try EvalReport.decodeJSON(from: json)
        #expect(r.results == [TaskResult(taskID: "spm-module-split", trials: 5, passes: 2)])
        #expect(r.runAt == Date(timeIntervalSince1970: 1_797_206_400))
        #expect(r.metadata == nil)
    }

    @Test func acceptsFractionalSecondsAndMetadata() throws {
        let json = Data("""
        {"modelID": "m", "suiteVersion": "v", "runAt": "2026-12-14T00:00:00.250Z",
         "metadata": {"harness": "1.4.0"}, "results": []}
        """.utf8)
        let r = try EvalReport.decodeJSON(from: json)
        #expect(r.runAt == Date(timeIntervalSince1970: 1_797_206_400.25))
        #expect(r.metadata == ["harness": "1.4.0"])
    }

    @Test func rejectsNonISODates() {
        let json = Data(#"{"modelID": "m", "suiteVersion": "v", "runAt": "14/12/2026", "results": []}"#.utf8)
        #expect(throws: DecodingError.self) { try EvalReport.decodeJSON(from: json) }
    }

    @Test func reportsMetadataChangesSoADriftHoldIsNotBlamedOnTheModelBlindly() {
        let a = EvalReport(modelID: "m", suiteVersion: "v", runAt: Date(timeIntervalSince1970: 0),
                           results: [TaskResult(taskID: "t", trials: 5, passes: 5)],
                           metadata: ["xcode": "27.2", "prompt": "p1", "agent": "1.0"])
        let b = EvalReport(modelID: "m", suiteVersion: "v", runAt: Date(timeIntervalSince1970: 1),
                           results: [TaskResult(taskID: "t", trials: 5, passes: 1)],
                           metadata: ["xcode": "27.3", "prompt": "p1", "harness": "2"])
        let out = RegressionGate.compare(baseline: a, candidate: b, policy: policy)
        #expect(out.kind == .drift)
        #expect(out.metadataChanges == ["agent", "harness", "xcode"])
        #expect(RegressionGate.compare(baseline: a, candidate: a, policy: policy).metadataChanges.isEmpty)
    }

    @Test func incomparableReasonsReadWell() {
        #expect(IncomparableReason.duplicateTask(side: .candidate, taskID: "a").description == "candidate lists task a twice")
    }
}
