import Foundation

public struct GatePolicy: Hashable, Sendable {
    /// The largest drop in a task's pass rate that still counts as "no regression",
    /// in percentage points (0...100). 20 means 5/5 -> 4/5 is allowed, 5/5 -> 3/5 is not.
    public let maxDropPercentagePoints: Int
    /// Fewer trials than this on either side, and the task cannot be judged.
    public let minTrials: Int

    public init(maxDropPercentagePoints: Int, minTrials: Int) {
        self.maxDropPercentagePoints = min(100, max(0, maxDropPercentagePoints))
        self.minTrials = max(1, minTrials)
    }
}

public enum Finding: Hashable, Sendable {
    case regressed(taskID: String, baseline: TaskResult, candidate: TaskResult)
    case missingInCandidate(taskID: String)
    case insufficientTrials(taskID: String, trials: Int, required: Int)
}

public enum GateVerdict: Hashable, Sendable {
    /// Every baseline task was run often enough and none dropped past the policy.
    /// The gate trusts the counts it is given: your runner must derive them from each
    /// task's own checks, kept out of the agent's reach.
    case promote
    /// At least one finding. Nothing ships until a person reads the diffs behind it.
    case hold([Finding])
    /// The two reports cannot be compared at all.
    case incomparable(IncomparableReason)
}

public enum ReportSide: String, Hashable, Sendable {
    case baseline, candidate
}

public enum IncomparableReason: Hashable, Sendable, CustomStringConvertible {
    case suiteVersionMismatch(baseline: String, candidate: String)
    case candidateOlderThanBaseline
    case emptyBaseline
    case invalidCounts(side: ReportSide, taskID: String, trials: Int, passes: Int)
    case duplicateTask(side: ReportSide, taskID: String)

    public var description: String {
        switch self {
        case .suiteVersionMismatch(let b, let c): return "suite versions differ: \(b) vs \(c)"
        case .candidateOlderThanBaseline: return "drift run is older than its approved baseline; check the argument order"
        case .emptyBaseline: return "baseline has no tasks"
        case .invalidCounts(let side, let id, let t, let p):
            return "\(side.rawValue) task \(id) has \(p) passes out of \(t) trials (trials must be 1...\(RegressionGate.maxTrials))"
        case .duplicateTask(let side, let id): return "\(side.rawValue) lists task \(id) twice"
        }
    }
}

public enum CheckKind: Equatable, Sendable {
    /// Different model IDs: you are deciding whether to move to a new model.
    case migration
    /// Same model ID string on both reports: a drop here happened without any version bump.
    /// Compare tonight's run with an approved baseline that only a person replaces, not
    /// with last night's run, or a task can slide one tolerated step every night.
    /// IDs are compared as exact strings, so use the same form (alias or dated ID) on both sides.
    case drift
}

public struct GateReport: Hashable, Sendable {
    public let kind: CheckKind
    public let verdict: GateVerdict
    /// Metadata keys whose values differ between the two reports (sorted). A drift hold
    /// with a changed harness, prompt or Xcode version may not be the model at all.
    public let metadataChanges: [String]

    public init(kind: CheckKind, verdict: GateVerdict, metadataChanges: [String] = []) {
        self.kind = kind
        self.verdict = verdict
        self.metadataChanges = metadataChanges
    }
}

public enum RegressionGate {
    public static func compare(baseline: EvalReport, candidate: EvalReport, policy: GatePolicy) -> GateReport {
        let report = verdict(baseline: baseline, candidate: candidate, policy: policy)
        return GateReport(kind: report.kind, verdict: report.verdict,
                          metadataChanges: metadataChanges(baseline.metadata ?? [:], candidate.metadata ?? [:]))
    }

    static func metadataChanges(_ a: [String: String], _ b: [String: String]) -> [String] {
        Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted()
    }

    private static func verdict(baseline: EvalReport, candidate: EvalReport, policy: GatePolicy) -> GateReport {
        let kind: CheckKind = baseline.modelID == candidate.modelID ? .drift : .migration
        if let problem = validationProblem(baseline, side: .baseline) ?? validationProblem(candidate, side: .candidate) {
            return GateReport(kind: kind, verdict: .incomparable(problem))
        }
        guard baseline.suiteVersion == candidate.suiteVersion else {
            return GateReport(kind: kind, verdict: .incomparable(
                .suiteVersionMismatch(baseline: baseline.suiteVersion, candidate: candidate.suiteVersion)))
        }
        // Only drift has a direction in time. A migration compares two runs from the same
        // night, which may start in either order.
        guard kind == .migration || candidate.runAt >= baseline.runAt else {
            return GateReport(kind: kind, verdict: .incomparable(.candidateOlderThanBaseline))
        }
        guard !baseline.results.isEmpty else {
            return GateReport(kind: kind, verdict: .incomparable(.emptyBaseline))
        }

        var candidateByID: [String: TaskResult] = [:]
        for result in candidate.results { candidateByID[result.taskID] = result }

        var findings: [Finding] = []
        for base in baseline.results {
            guard let cand = candidateByID[base.taskID] else {
                findings.append(.missingInCandidate(taskID: base.taskID))
                continue
            }
            let fewest = min(base.trials, cand.trials)
            if fewest < policy.minTrials {
                findings.append(.insufficientTrials(taskID: base.taskID, trials: fewest, required: policy.minTrials))
                continue
            }
            if dropExceeds(baseline: base, candidate: cand, maxDrop: policy.maxDropPercentagePoints) {
                findings.append(.regressed(taskID: base.taskID, baseline: base, candidate: cand))
            }
        }
        return GateReport(kind: kind, verdict: findings.isEmpty ? .promote : .hold(findings))
    }

    /// True when candidateRate < baselineRate - maxDrop/100, in exact integer arithmetic:
    /// cp/ct < bp/bt - d/100  <=>  100*cp*bt < 100*bp*ct - d*bt*ct.
    static func dropExceeds(baseline: TaskResult, candidate: TaskResult, maxDrop: Int) -> Bool {
        let bp = Int64(baseline.passes), bt = Int64(baseline.trials)
        let cp = Int64(candidate.passes), ct = Int64(candidate.trials), d = Int64(maxDrop)
        return 100 * cp * bt < 100 * bp * ct - d * bt * ct
    }

    /// Upper bound on trials per task, so the Int64 maths above cannot overflow
    /// (at most 100 * 100_000 * 100_000 = 1e12), on 32-bit platforms too.
    public static let maxTrials = 100_000

    static func validationProblem(_ report: EvalReport, side: ReportSide) -> IncomparableReason? {
        var seen = Set<String>()
        for result in report.results {
            if result.trials < 1 || result.trials > maxTrials || result.passes < 0 || result.passes > result.trials {
                return .invalidCounts(side: side, taskID: result.taskID, trials: result.trials, passes: result.passes)
            }
            if !seen.insert(result.taskID).inserted {
                return .duplicateTask(side: side, taskID: result.taskID)
            }
        }
        return nil
    }
}
