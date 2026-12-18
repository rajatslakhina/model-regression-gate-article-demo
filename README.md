# ModelReleaseGate

The model under your coding agent or app feature has its own release schedule. This package gives an iOS team a release rule for it: **check every pinned model ID against its retirement date, and let a model change through only when no golden task dropped by more than your tolerance.**

Companion demo for the article *Your iOS Team's AI Model Can Regress Without a Version Bump. Gate It Like a Dependency.*
Article: [Your iOS Team's AI Model Can Regress Without a Version Bump. Gate It Like a Dependency.](https://medium.com/@er.rajatlakhina/your-ios-teams-ai-model-can-regress-without-a-version-bump-gate-it-like-a-dependency-c539b2c20813)

It contains:

- **`ModelReleaseGate`**, a small Swift module (no dependencies, no network calls):
  - `PinCheck`: checks each `ModelPin` against its `Lifecycle` (`.active(notRetiredBefore:)`, `.deprecated(retiresOn:)`, `.retired`; `Lifecycle(modelsAPILifecycle:retiresAt:notRetiredBefore:)` maps Anthropic's Models API fields), in whole UTC days, so every machine gives the same answer. Status is `.active`, `.recheck` (no retirement was scheduled, but today is on or past the provider's earliest possible date), `.deprecated(daysLeft:)`, `.migrateNow(daysLeft:)` inside your warning window (or with no date set yet, `daysLeft: nil`), `.overdue` (still deprecated, but on or past its scheduled date: requests may fail at any time), or `.retired` (only when the provider's lifecycle says so).
  - `RegressionGate`: compares two runs of your golden-task suite (`EvalReport`, Codable, written by your runner) and returns `.promote`, `.hold([Finding])` or `.incomparable(reason)`. When both runs used the same model ID string it is a **drift** check; otherwise it is a **migration** check. `metadataChanges` lists any metadata keys (agent, prompt, Xcode version) that differ between the two runs.
- **`ModelReleaseGateSamples`**, the demo's sample data, kept in the package so tests pin every sample-data number the article quotes. It is demo data, not covered by semantic versioning: depend only on `ModelReleaseGate`.
- **`Demo.xcodeproj`**, a SwiftUI app with three tabs (Pins, Migrate, Drift) that uses both through a local package reference.

![Migration check screen on the iOS Simulator: HOLD with 1 finding. Four tasks improve, string-catalog-migration is unchanged at 5/5, spm-module-split drops from 5/5 to 2/5](Demo/Screenshots/gate.png)

## Requirements

- Tested only with Xcode 27.3 / Swift 6.4.4. It should work with Xcode 16 or later (Swift 6 tools, project format 77); versions between 16 and 27.3 are untested.
- Package: iOS 17, macOS 14. Demo app: iOS 18 Simulator or later.

## The rule

```swift
let report = RegressionGate.compare(
    baseline: approvedBaseline,   // committed EvalReport, replaced only after review
    candidate: tonight,           // EvalReport your runner just wrote
    policy: GatePolicy(maxDropPercentagePoints: 20, minTrials: 5)
)
switch report.verdict {
case .promote: break                         // ship the change
case .hold(let findings): print(findings)    // a person reads the failing trials' diffs
case .incomparable(let reason): print(reason)
}
```

The gate holds when, for any task in the baseline:

- the candidate's pass rate is more than `maxDropPercentagePoints` below the baseline's (rates are compared in exact integer arithmetic, so 8/10 against 5/5 is judged as 80% against 100%);
- the candidate did not run the task;
- either side ran it fewer than `minTrials` times.

Findings come back in baseline order. The gate returns `.incomparable(IncomparableReason)` when: the suite versions differ; (drift only) tonight's run is older than the approved baseline; the baseline has no tasks; a task ID appears twice; or a count is impossible (negative passes, passes above trials, fewer than 1 trial, or more than 100,000 trials).

Tasks that exist only in the candidate are ignored. Improvements on other tasks never offset a regression: there is no average anywhere in the gate.

**Drift needs a fixed baseline.** Compare tonight's run with an approved baseline report that is committed to the repo and replaced only after a person signs off. Comparing with last night's run lets a task fall one tolerated step every night: 5/5, 4/5, 3/5, 2/5 promotes each night at a 20-point tolerance. The test `aRollingBaselineMissesASlowSlideThatAnApprovedBaselineCatches` pins this.

```swift
let pin = ModelPin(role: "pr-review-agent", modelID: "claude-opus-4-5-20251101",
                   lifecycle: .deprecated(retiresOn: retirementDate)) // 2027-01-22
PinCheck.status(of: pin, asOf: .now, warningWindowDays: 45)
// on 2026-12-18: .migrateNow(daysLeft: 35); from 2027-01-22, until the lifecycle says retired: .overdue
```

## The JSON your runner writes

Use `EvalReport.decodeJSON(from:)` and `encodedJSON()` (or `GateJSON.decoder()` / `.encoder()`): dates are ISO 8601. They are read with or without fractional seconds (so JavaScript's `toISOString()` works) and written with milliseconds. A default `JSONDecoder` expects seconds since 2001 and will reject this file. `metadata` is optional and never affects the verdict, but `metadataChanges` lists the keys that differ between the two runs: record the agent, harness, prompt and Xcode versions there so a hold can be diagnosed.

```json
{
  "modelID": "claude-opus-4-5-20251101",
  "suiteVersion": "golden-v3",
  "runAt": "2026-12-14T00:00:00Z",
  "metadata": { "agent": "claude-code 2.1.334", "prompt": "golden-prompts@a1b2c3d" },
  "results": [
    { "taskID": "spm-module-split", "trials": 5, "passes": 2 }
  ]
}
```

`ModelPin` (role, modelID, lifecycle) encodes its lifecycle as `{"deprecated": {"retiresOn": "…"}}`, `{"active": {"notRetiredBefore": "…"}}` (either date key may be omitted when there is no date) or `{"retired": {}}`. With `GateJSON`, dates are ISO 8601 there too.

## Add it to your project

```swift
// Package.swift
.package(url: "https://github.com/rajatslakhina/model-regression-gate-article-demo.git", from: "1.0.0"),
// target dependencies
.product(name: "ModelReleaseGate", package: "model-regression-gate-article-demo"),
```

In Xcode: File > Add Package Dependencies, paste the repo URL, and add the `ModelReleaseGate` library.

## How to run the demo

1. `git clone https://github.com/rajatslakhina/model-regression-gate-article-demo.git`
2. Open `Demo.xcodeproj` in Xcode.
3. Pick an iPhone Simulator and press Run.

No other setup. Optional launch arguments: `-screen pins|gate|drift` picks the first tab and `-asOf YYYY-MM-DD` fixes "today" for the Pins tab (otherwise the real date is used, so the day counts change over time).

Library only: `swift build` and `swift test`. Tests run through `swift test` (or the package in Xcode); the Demo scheme has no test action.

`Scripts/simulator-run.sh` builds the app, launches each tab on a fresh Simulator device with `-asOf 2026-12-18`, checks the app is still running, saves screenshots to `Demo/Screenshots`, and deletes the device. CI runs the same script. It does not assert what the screens show; the numbers on them are pinned by `SampleDataTests`, and the screenshots were checked by eye.

## What the demo data is

- **Pins tab:** real Claude model IDs and dates Anthropic published. The 4.5 pins use dated IDs, because the short 4.5 IDs are aliases that Anthropic's [pinning guarantee](https://platform.claude.com/docs/en/about-claude/models/model-ids-and-versions) does not cover. From the [release notes](https://platform.claude.com/docs/en/release-notes/overview): Claude Sonnet 4.5 retired on the Claude API on 30 Nov 2026; Claude Opus 4.5 is scheduled to retire there on 22 Jan 2027 (schedules can be revised). From the [models overview](https://platform.claude.com/docs/en/models/overview): Claude Opus 5.5 is not retired before 22 Sep 2027. Dates on other platforms can differ.
- **Migrate and Drift tabs:** **made-up results with placeholder model IDs** (`model-current`, `model-candidate`). They show how the gate reads results and say nothing about any real model.

![Pins screen as of 2026-12-18: claude-opus-5-5 active, claude-opus-4-5-20251101 migrate now with 35 days left, claude-sonnet-4-5-20250929 retired](Demo/Screenshots/pins.png)

## Using it on your own codebase

1. Pick 5 to 10 golden tasks from merged PRs your team cared about: a refactor, a test-writing job, a concurrency fix, a migration step. Each needs a check you can run without a person: it builds, the tests pass, the diff stays inside the expected files. For a test-writing task, "the new tests pass" proves nothing; require that they fail on a commit with a seeded bug and pass on the fix.
2. Write a runner (this repo doesn't include one). For each task and each trial it: checks out the task's starting commit into a fresh worktree; runs your agent headless, in a sandbox, against the pinned model ID with a time limit; restores the existing test files, `Package.swift`, test plans, schemes and build scripts from the starting commit and rejects diffs that touch them (for test-writing tasks, keep the agent's new test files and run them against the seeded-bug commit); runs the checks in the same sandbox with no API key, no network and no write access to the report or baseline, because the checks execute code the agent wrote; the agent also runs code it writes during its own session, in the same sandbox as its API key, so use a dedicated, low-limit key per run and allow network access only to the model provider; then a separate process reads the results (for example the `.xcresult` bundle), counts a pass only if every check succeeded, and writes one `EvalReport` JSON.
3. Nightly: compare tonight's report with the **approved baseline** for the same pinned ID (drift). Before switching models: run the current model and the candidate on the same night and compare those two reports (migration). For a newly launched model, run the migration check again a week later before approving it: launch-week numbers may not be its steady state. After you switch, have a person approve the candidate's migration-night report (or a fresh run) as the drift baseline for the new pinned ID.
4. Fail the CI job on `.hold` or `.incomparable`, and attach the failing trials' diffs and transcripts as private artifacts.
5. Keep your `ModelPin` list in the repo, refresh `lifecycle` and `retires_at` nightly from the provider's Models API (Anthropic's [List Models](https://platform.claude.com/docs/en/api/models/list); map them with `Lifecycle(modelsAPILifecycle:retiresAt:notRetiredBefore:)`), and fail CI when a pin reaches `.migrateNow`, `.overdue`, `.retired` or `.recheck`. Retired models are left out of the list by default: query each pin with `GET /v1/models/{model_id}`, or list with `lifecycle[]=active&lifecycle[]=deprecated&lifecycle[]=retired`, and treat a pin missing from the response, or a `lifecycle` value the initializer doesn't recognise (it returns nil), as a CI failure. The API returns no "not sooner than" date for active models; if you want `.recheck`, copy that date from the [models overview](https://platform.claude.com/docs/en/models/overview).

A gate as a Swift test. Put it in a separate test target that only the nightly job runs, or keep the trait below, so a developer's `swift test` doesn't fail when the files are missing (paths relative to the package root, where `swift test` runs):

```swift
import Foundation
import Testing
import ModelReleaseGate

@Test(.enabled(if: ProcessInfo.processInfo.environment["MODEL_GATE"] != nil))
func modelGate() throws {
    let baseline = try EvalReport.decodeJSON(from: Data(contentsOf: URL(fileURLWithPath: "evals/approved-baseline.json")))
    let tonight = try EvalReport.decodeJSON(from: Data(contentsOf: URL(fileURLWithPath: "evals/tonight.json")))
    let report = RegressionGate.compare(baseline: baseline, candidate: tonight,
                                        policy: GatePolicy(maxDropPercentagePoints: 20, minTrials: 5))
    #expect(report.verdict == .promote, "\(report.verdict)")
}
```

## Questions you might have

**I already pin the model ID. Why isn't that enough?**
Pin the dated ID: Anthropic's [model IDs page](https://platform.claude.com/docs/en/about-claude/models/model-ids-and-versions) says the pinning guarantee "covers model IDs, not the convenience aliases that the Claude API accepts for some earlier models." Even a real pin doesn't move the retirement date, and the same page says "occasionally, infrastructure updates produce minor differences in observable behavior even when the model ID and weights have not changed." A nightly drift check against an approved baseline is how you'd notice a change like that, if it is large enough to move a task past your tolerance.

**Why not just read the Models API?**
Do: it tells you `lifecycle` and `retires_at`, and that's how the pin list should be refreshed. It can't tell you whether the model still does your team's tasks; that's what the golden suite is for.

**What if the gate holds and the current model is about to retire?**
A hold doesn't mean stay on the old model. Fix the prompt or tooling for the task that regressed, try another candidate, or accept the regression in writing, before the retirement date.

**Does it work with other providers, Apple's on-device model, or an in-app AI feature?**
`RegressionGate` only reads pass counts, so any model works. For other providers, build `Lifecycle` from their deprecation data yourself. For an in-app feature, a golden task is a fixed input with an automatic check on the output (a schema, a required field, a banned phrase) rather than a build.

**Can a critical task have a stricter tolerance?**
The policy is global. Run a second `compare` with a stricter `GatePolicy` on reports filtered to the critical tasks.

**What happens when I change the suite?**
Bump `suiteVersion`. Every comparison against the old baseline becomes `.incomparable` until you record and approve a new baseline, so do both on the same night.

**Has it caught anything real?**
This repo ships the gate with sample data only. It is not a report of results from a production codebase.

**How is this different from an eval platform?**
Keep the platform and have it write the `EvalReport` JSON. The gate adds two things a dashboard usually doesn't: it fails CI when any single task drops past your tolerance, whatever the aggregate, and it checks your pins against retirement dates, in Swift, from a test in your nightly CI job. It doesn't call a model.

**Why Swift and not a Python script?**
So the rule lives in the iOS team's own toolchain, code review and test runner, next to the code the agent is changing. The logic is small enough to port if you'd rather not.

**Why 5 trials and a 20-point tolerance?**
With 5 trials, one flaky failure is exactly 20 points, so the default tolerates a single flaky trial and holds on anything worse. To catch smaller slides (say 10 points) you need more trials. Set `minTrials` and the tolerance to match what you are willing to miss.

**How often will it cry wolf?**
Often enough to plan for. A task that really passes 80% of the time scores 3/5 or worse about 26% of the time; if its approved baseline happened to be 5/5, each of those is a hold (against a 4/5 baseline, about 6%). Across several tasks the false holds add up. Rerun a held task with more trials before escalating, and record baselines with more trials than nightly runs.

**What does it cost?**
Six tasks at five trials is 30 agent runs per model per night: time one task and read its token usage, then multiply both by 30. The larger costs are choosing tasks with honest, automatic checks and building the runner (step 2 above); that runner, not this library, is most of the work.

**Why not ask the agent whether it did the job?**
A model's description of its own work is not evidence (as Drew Breunig puts it, asking a model doesn't prove anything). Count passes from builds, tests and diff rules that the agent can't edit.

## Honest limits

- The gate trusts the counts it is given. It does not know how a pass was decided. Keep checks out of the agent's reach (restore test and check files before running them, reject diffs that touch them) and protect the baseline JSON like any other CI artifact.
- The checks execute agent-written code. Run them sandboxed with no API key, no network and no write access to the report or baseline, and have a separate process write the `EvalReport`.
- The agent also runs code it writes during its own session, in the same sandbox as its API key: use a dedicated, low-limit key per run, and allow network access only to the model provider.
- Compare drift against a fixed, approved baseline. A rolling baseline lets a task fall 20 points a night indefinitely.
- No statistics beyond the tolerance and the trial minimum. Small trial counts only catch large drops, and flaky tasks will cause false holds.
- A drift hold says *that* a task got worse on the same model ID, not *why*. The cause could be the provider, your prompt, a tool change, or a flaky environment. `metadataChanges` only covers what your runner recorded.
- Model IDs are compared as exact strings, so `claude-opus-4-5` and `claude-opus-4-5-20251101` count as a migration even while the alias resolves to that snapshot. Anthropic's pinning guarantee covers the dated ID, not the alias: for pre-4.6 models, pin and record the dated ID.
- The library never fetches lifecycle data: refresh `lifecycle` and `retires_at` from the provider's Models API in CI, because retirement schedules can be revised until retirement happens. The API has no floor date for active models. Dates on other platforms can differ (for example Amazon Bedrock or Google Cloud, Google managed); check Anthropic's [model deprecations](https://platform.claude.com/docs/en/about-claude/model-deprecations) page. `.recheck` is the reminder to look again.
- Golden-task runs send your code to the model provider, 30 or more times a night. Check your data-retention terms, and run the agent with no secrets beyond its API key and no write access to the baseline.
- Results for tasks that are only in the candidate are ignored.
- One `GatePolicy` applies to every task in a comparison.
- The gate doesn't check that migration runs come from the same night; your CI has to schedule them that way.
- Diffs and transcripts attached to CI contain your code. Keep them in private artifacts with short retention, and never attach them on public or fork-triggered runs.

## Verification status

What actually ran for this version, on 18 Dec 2026, on a Mac with Xcode 27.3 / Swift 6.4.4:

- Clean build (`rm -rf .build`) with `swift build -Xswiftc -warnings-as-errors`, library and tests: no warnings.
- `swift test`: 47 tests in 3 suites passed, also with `TZ=America/Los_Angeles` and `TZ=Asia/Kolkata`.
- `Scripts/simulator-run.sh` on a fresh iPhone 18 Pro Simulator (iOS 27.3): the app built, launched on each of the three tabs and stayed running; the screenshots in `Demo/Screenshots` come from that run.
- CI on GitHub Actions (macos-26 runners), first push: both jobs passed. `library` built with warnings as errors and ran the 47 tests in the default, Los Angeles and Kolkata time zones; `demo-on-simulator` ran the same Simulator script and uploaded the three screenshots. Current status: the [Actions tab](https://github.com/rajatslakhina/model-regression-gate-article-demo/actions).

`docs/images` holds the article's header and overview diagram.

## Sources

- Claude Developer Platform release notes (Sonnet 4.5 retirement, Opus 4.5 deprecation): https://platform.claude.com/docs/en/release-notes/overview
- Claude models overview (retirement commitments): https://platform.claude.com/docs/en/models/overview
- Claude model IDs and versioning (pinning guarantee, aliases, infrastructure updates): https://platform.claude.com/docs/en/about-claude/models/model-ids-and-versions
- Claude List Models API (`lifecycle`, `retires_at`): https://platform.claude.com/docs/en/api/models/list
- Drew Breunig, "Proactivity Can Read as Sabotage" (27 Nov 2026): https://www.dbreunig.com/2026/11/27/proactivity-can-read-as-sabotage.html
- TechCrunch, 28 Nov 2026, "Anthropic denies that Claude is trained to sabotage work": https://techcrunch.com/2026/11/28/anthropic-denies-that-claude-is-trained-to-sabotage-work/

## License

MIT. See [LICENSE](LICENSE).
