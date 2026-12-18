import Foundation

/// Where a pinned model is in its provider's lifecycle. The library never fetches it:
/// have CI refresh it from the provider's Models API (Anthropic's returns `lifecycle` and
/// `retires_at` per model, see `init(modelsAPILifecycle:retiresAt:notRetiredBefore:)`).
public enum Lifecycle: Codable, Hashable, Sendable {
    /// No retirement scheduled. `notRetiredBefore` is the provider's earliest possible
    /// retirement date (Anthropic's models overview lists one; its Models API doesn't), or nil.
    case active(notRetiredBefore: Date?)
    /// Deprecated. `retiresOn` is the scheduled retirement date, or nil if none is set yet.
    /// Providers can revise the date until retirement happens, so refresh it.
    case deprecated(retiresOn: Date?)
    /// The provider has retired the model; requests to it fail.
    case retired

    /// Maps the fields Anthropic's List Models API returns (`lifecycle`, `retires_at`).
    /// The API has no "not sooner than" floor for active models: pass it from the models
    /// overview if you track it. Returns nil for a lifecycle string it doesn't know.
    public init?(modelsAPILifecycle lifecycle: String, retiresAt: Date?, notRetiredBefore: Date? = nil) {
        switch lifecycle {
        case "active": self = .active(notRetiredBefore: notRetiredBefore)
        case "deprecated": self = .deprecated(retiresOn: retiresAt)
        case "retired": self = .retired
        default: return nil
        }
    }
}

/// One model ID pinned for one job your team gives an agent or an app feature.
public struct ModelPin: Codable, Hashable, Sendable {
    public let role: String
    public let modelID: String
    public let lifecycle: Lifecycle

    public init(role: String, modelID: String, lifecycle: Lifecycle) {
        self.role = role
        self.modelID = modelID
        self.lifecycle = lifecycle
    }
}

public enum PinStatus: Equatable, Sendable {
    /// No retirement scheduled, and today is before the provider's earliest possible date.
    case active
    /// No retirement was scheduled when the lifecycle was last refreshed, but today is on or
    /// past the earliest possible retirement date. Re-check the provider's Models API
    /// (`lifecycle`, `retires_at`) and its models overview.
    case recheck
    /// Deprecated, but more days left than the warning window.
    case deprecated(daysLeft: Int)
    /// Deprecated and inside the warning window, or deprecated with no date set yet
    /// (`daysLeft` is nil): start the migration now.
    case migrateNow(daysLeft: Int?)
    /// Still marked deprecated, but on or after its scheduled retirement date. Anthropic's
    /// Models API calls this "overdue": requests may start failing at any time.
    case overdue
    /// The provider's lifecycle says retired: requests to the model fail.
    case retired
}

public enum PinCheck {
    /// Whole UTC days from `date` to `retiresOn`, so the answer does not depend on the
    /// device's time zone.
    public static func daysLeft(from date: Date, until retiresOn: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? .current
        let start = calendar.startOfDay(for: date)
        let end = calendar.startOfDay(for: retiresOn)
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }

    /// - Parameter warningWindowDays: how many days before retirement a pin becomes
    ///   `.migrateNow`. Must be zero or more; negative values are treated as zero.
    public static func status(of pin: ModelPin, asOf date: Date, warningWindowDays: Int) -> PinStatus {
        switch pin.lifecycle {
        case .retired:
            return .retired
        case .active(let notRetiredBefore):
            guard let floor = notRetiredBefore else { return .active }
            return daysLeft(from: date, until: floor) <= 0 ? .recheck : .active
        case .deprecated(let retiresOn):
            guard let retiresOn else { return .migrateNow(daysLeft: nil) }
            let left = daysLeft(from: date, until: retiresOn)
            if left <= 0 { return .overdue }
            if left <= max(0, warningWindowDays) { return .migrateNow(daysLeft: left) }
            return .deprecated(daysLeft: left)
        }
    }
}
