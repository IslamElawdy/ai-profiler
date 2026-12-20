import Foundation

/// How CPU figures are counted. The app measures per core, like Activity
/// Monitor and `top`: 100% is one core, so a session using four cores shows
/// 400%. As a share of the whole Mac the same load is 400% ÷ cores.
public enum CPUScale: String, CaseIterable, Identifiable, Sendable {
    case perCore
    case wholeMac

    public static let `default` = CPUScale.perCore

    public var id: String { rawValue }

    /// The setting's choice, short enough for a menu in the settings window.
    public var label: String {
        switch self {
        case .perCore: "Per core"
        case .wholeMac: "Whole Mac"
        }
    }

    /// The line under the choice: what 100% means in each scale on this Mac.
    public static func explanation(cores: Int) -> String {
        "Per core: 100% is one core, like Activity Monitor. Whole Mac: 100% is all \(cores) cores."
    }

    /// A per-core figure in this scale. With no core count known it stays
    /// per core rather than dividing by zero.
    public func percent(_ perCore: Double, cores: Int) -> Double {
        self == .wholeMac && cores > 0 ? perCore / Double(cores) : perCore
    }

    /// "CPU 40%".
    public func text(_ perCore: Double, cores: Int) -> String {
        "CPU \(Int(percent(perCore, cores: cores).rounded()))%"
    }

    /// The cores macOS schedules on: performance and efficiency cores alike.
    public static var cores: Int { ProcessInfo.processInfo.activeProcessorCount }
}
