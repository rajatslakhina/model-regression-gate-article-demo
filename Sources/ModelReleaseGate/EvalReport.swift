import Foundation

/// Pass counts for one golden task: how many of `trials` independent runs your runner
/// counted as passing the task's own checks (build, tests, a diff rule). The gate can't
/// verify how a pass was decided.
public struct TaskResult: Codable, Hashable, Sendable {
    public let taskID: String
    public let trials: Int
    public let passes: Int

    public init(taskID: String, trials: Int, passes: Int) {
        self.taskID = taskID
        self.trials = trials
        self.passes = passes
    }
}

/// One run of the golden suite against one model ID. Your CI writes this as JSON;
/// the gate only reads it. The library does not call any model.
public struct EvalReport: Codable, Hashable, Sendable {
    public let modelID: String
    public let suiteVersion: String
    public let runAt: Date
    public let results: [TaskResult]
    /// Free-form context that never affects the verdict; `GateReport.metadataChanges` lists
    /// the keys that differ between two runs. Record agent/harness, prompt and Xcode versions.
    public let metadata: [String: String]?

    public init(modelID: String, suiteVersion: String, runAt: Date, results: [TaskResult],
                metadata: [String: String]? = nil) {
        self.modelID = modelID
        self.suiteVersion = suiteVersion
        self.runAt = runAt
        self.results = results
        self.metadata = metadata
    }
}

/// The JSON format the gate reads and writes: dates are ISO 8601 strings. It reads them
/// with or without fractional seconds and writes milliseconds, so precision below a
/// millisecond is lost on a round trip.
/// Use these instead of a default `JSONDecoder`, which expects seconds since 2001.
public enum GateJSON {
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            let plain = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = plain.date(from: text) ?? fractional.date(from: text) { return date }
            throw DecodingError.dataCorruptedError(in: container,
                debugDescription: "Expected an ISO 8601 date, got \(text)")
        }
        return decoder
    }

    /// Writes dates with millisecond precision ("2026-12-14T00:00:00.250Z").
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension EvalReport {
    /// Reads a report written by your eval runner, with ISO 8601 dates.
    public static func decodeJSON(from data: Data) throws -> EvalReport {
        try GateJSON.decoder().decode(EvalReport.self, from: data)
    }

    public func encodedJSON() throws -> Data {
        try GateJSON.encoder().encode(self)
    }
}
