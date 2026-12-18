import SwiftUI
import ModelReleaseGate
import ModelReleaseGateSamples

@main
struct DemoApp: App {
    var body: some Scene {
        WindowGroup { RootView(launch: LaunchOptions(arguments: ProcessInfo.processInfo.arguments)) }
    }
}

/// Launch arguments: `-screen pins|gate|drift` picks the first tab;
/// `-asOf YYYY-MM-DD` fixes "today" for the pins screen (default: the real date).
struct LaunchOptions {
    var screen = "pins"
    var asOf = Date()

    init(arguments: [String]) {
        if let i = arguments.firstIndex(of: "-screen"), arguments.indices.contains(i + 1) {
            screen = arguments[i + 1]
        }
        if let i = arguments.firstIndex(of: "-asOf"), arguments.indices.contains(i + 1) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyy-MM-dd"
            if let d = f.date(from: arguments[i + 1]) { asOf = d }
        }
    }
}

struct RootView: View {
    let launch: LaunchOptions
    @State private var tab: String

    init(launch: LaunchOptions) {
        self.launch = launch
        _tab = State(initialValue: ["pins", "gate", "drift"].contains(launch.screen) ? launch.screen : "pins")
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { PinsView(asOf: launch.asOf) }
                .tabItem { Label("Pins", systemImage: "pin") }.tag("pins")
            NavigationStack {
                GateView(title: "Migration check", baseline: SampleData.migrationBaseline,
                         candidate: SampleData.migrationCandidate)
            }
            .tabItem { Label("Migrate", systemImage: "arrow.right.circle") }.tag("gate")
            NavigationStack {
                GateView(title: "Drift check", baseline: SampleData.driftApprovedBaseline,
                         candidate: SampleData.driftTonight)
            }
            .tabItem { Label("Drift", systemImage: "waveform.path.ecg") }.tag("drift")
        }
    }
}

struct PinsView: View {
    let asOf: Date

    var body: some View {
        List {
            Section {
                ForEach(SampleData.pins, id: \.role) { pin in
                    let status = PinCheck.status(of: pin, asOf: asOf, warningWindowDays: SampleData.warningWindowDays)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pin.role).font(.headline)
                        Text(pin.modelID).font(.system(.subheadline, design: .monospaced))
                        Text(describe(status)).font(.subheadline.weight(.semibold)).foregroundStyle(color(status))
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("As of \(asOf.formatted(Date.ISO8601FormatStyle().year().month().day())) (UTC) · warn \(SampleData.warningWindowDays) days ahead")
            } footer: {
                Text("Real model IDs and dates from Anthropic's release notes and models overview. A pinned ID fixes the snapshot. It does not fix the serving infrastructure behind it, or the retirement date.")
            }
        }
        .navigationTitle("Model pins")
    }

    private func describe(_ s: PinStatus) -> String {
        switch s {
        case .active: return "Active"
        case .recheck: return "Re-check · on or past its earliest retirement date"
        case .deprecated(let d): return "Deprecated · \(d) days left"
        case .migrateNow(let d): return d.map { "Migrate now · \($0) days left" } ?? "Migrate now · no retirement date set"
        case .overdue: return "Overdue · on or past its retirement date, requests may fail"
        case .retired: return "Retired · requests fail"
        }
    }

    private func color(_ s: PinStatus) -> Color {
        switch s {
        case .active: return .green
        case .recheck: return .orange
        case .deprecated: return .orange
        case .migrateNow, .overdue, .retired: return .red
        }
    }
}

struct GateView: View {
    let title: String
    let baseline: EvalReport
    let candidate: EvalReport

    private var report: GateReport {
        RegressionGate.compare(baseline: baseline, candidate: candidate, policy: SampleData.policy)
    }

    private var flagged: Set<String> {
        guard case .hold(let findings) = report.verdict else { return [] }
        return Set(findings.map { finding -> String in
            switch finding {
            case .regressed(let id, _, _), .missingInCandidate(let id), .insufficientTrials(let id, _, _): return id
            }
        })
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verdictText).font(.title2.bold()).foregroundStyle(verdictColor)
                    Text(kindText).font(.subheadline)
                    Text("Policy: hold if any task drops more than \(SampleData.policy.maxDropPercentagePoints) points; at least \(SampleData.policy.minTrials) trials per task.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            Section {
                ForEach(baseline.results, id: \.taskID) { base in
                    let cand = candidate.results.first { $0.taskID == base.taskID }
                    HStack {
                        Text(base.taskID).font(.system(.footnote, design: .monospaced))
                        Spacer()
                        Text("\(base.passes)/\(base.trials) → \(cand.map { "\($0.passes)/\($0.trials)" } ?? "–")")
                            .font(.system(.footnote, design: .monospaced).weight(flagged.contains(base.taskID) ? .bold : .regular))
                            .foregroundStyle(flagged.contains(base.taskID) ? .red : .primary)
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(report.kind == .drift ? "Approved baseline" : "Baseline"): \(baseline.modelID) · \(day(baseline.runAt))")
                    Text("\(report.kind == .drift ? "Tonight" : "Candidate"): \(candidate.modelID) · \(day(candidate.runAt))")
                }
                .textCase(nil)
            } footer: {
                Text("Sample data, not measurements of any real model. In real use your runner counts passes from each task's own checks; the gate trusts those counts.")
            }
        }
        .navigationTitle(title)
    }

    private var verdictText: String {
        switch report.verdict {
        case .promote: return "PROMOTE"
        case .hold(let f): return "HOLD · \(f.count) finding\(f.count == 1 ? "" : "s")"
        case .incomparable: return "CANNOT COMPARE"
        }
    }

    private var verdictColor: Color {
        if case .promote = report.verdict { return .green }
        return .red
    }

    private var kindText: String {
        switch report.kind {
        case .migration: return "Different model IDs: deciding whether to switch."
        case .drift: return report.metadataChanges.isEmpty
            ? "Same pinned ID, approved baseline vs tonight. Model ID and recorded metadata unchanged."
            : "Same pinned ID, but changed: \(report.metadataChanges.joined(separator: ", ")). Check those first."
        }
    }

    private func day(_ d: Date) -> String { d.formatted(Date.ISO8601FormatStyle().year().month().day()) }
}
