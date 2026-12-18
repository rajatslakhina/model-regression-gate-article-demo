import Foundation
import ModelReleaseGate

/// Sample data for the demo app, kept in the package so the tests can pin every
/// sample-data number the article quotes. Demo data: not covered by semantic versioning.
/// - The pins use real model IDs and dates Anthropic publishes: the release notes
///   (30 Sep, 23 Nov and 30 Nov 2026) and the models overview (Opus 5.5's floor date).
///   The 4.5 pins use dated IDs because the short 4.5 IDs are aliases, which Anthropic's
///   pinning guarantee does not cover.
/// - The eval results are MADE UP. They use placeholder model IDs on purpose: they
///   show how the gate reads results and are not measurements of any real model.
public enum SampleData {
    public static func utc(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var c = DateComponents()
        c.year = y; c.month = m; c.day = d
        c.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: c) ?? .distantPast
    }

    public static let pins: [ModelPin] = [
        ModelPin(role: "refactor-agent", modelID: "claude-opus-5-5",
                 lifecycle: .active(notRetiredBefore: utc(2027, 9, 22))),
        ModelPin(role: "pr-review-agent", modelID: "claude-opus-4-5-20251101",
                 lifecycle: .deprecated(retiresOn: utc(2027, 1, 22))),
        // Retired on the Claude API on 30 Nov 2026; the Models API now reports `retired`.
        ModelPin(role: "test-writer", modelID: "claude-sonnet-4-5-20250929",
                 lifecycle: .retired),
    ]

    public static let policy = GatePolicy(maxDropPercentagePoints: 20, minTrials: 5)
    public static let warningWindowDays = 45

    private static let tasks = [
        "extract-protocol-refactor",
        "viewmodel-unit-tests",
        "swift6-sendable-fix",
        "string-catalog-migration",
        "xcodebuild-failure-triage",
        "spm-module-split",
    ]

    private static func report(_ model: String, _ date: Date, _ passes: [Int]) -> EvalReport {
        EvalReport(modelID: model, suiteVersion: "golden-v3", runAt: date,
                   results: zip(tasks, passes).map { TaskResult(taskID: $0.0, trials: 5, passes: $0.1) },
                   metadata: ["harness": "sample-runner 1.0", "prompt": "golden-prompts v3", "xcode": "27.3"])
    }

    // Migration: a candidate that improves on four tasks, ties one and loses one badly.
    public static let migrationBaseline = report("model-current", utc(2026, 12, 14), [4, 3, 4, 5, 3, 5])
    public static let migrationCandidate = report("model-candidate", utc(2026, 12, 14), [5, 5, 5, 5, 5, 2])

    // Drift: the SAME pinned ID. The approved baseline (committed, replaced only after a
    // person signs off) against tonight's run, with no version bump in between.
    public static let driftApprovedBaseline = report("model-current", utc(2026, 12, 1), [4, 3, 4, 5, 3, 5])
    public static let driftTonight = report("model-current", utc(2026, 12, 15), [4, 3, 1, 5, 3, 5])
}
