import Foundation
import ProfilerBarCore

enum SettingsKey {
    static let notifyFinished = "notifyFinished"
    static let notifyPermission = "notifyPermission"
    static let finishedThresholdSeconds = "finishedThresholdSeconds"
    static let autoRelease = "autoRelease"
    static let autoReleaseIdleSeconds = "autoReleaseIdleSeconds"
    static let autoReleaseMinimumRssMb = "autoReleaseMinimumRssMb"
    static let autoReleaseScope = "autoReleaseScope"
    static let notifyAutoRelease = "notifyAutoRelease"
    /// The values the menu bar shows, as `MenuBarSelection` stores them.
    static let menuBarMetrics = "menuBarMetrics"
    /// Older versions: one choice of four; read once to carry it over.
    static let legacyMenuBarStyle = "menuBarStyle"
    /// How CPU figures are counted, as a `CPUScale` raw value.
    static let cpuScale = "cpuScale"
    /// Not a setting the user sees: `ReleaseHistory`, as JSON.
    static let releaseHistory = "releaseHistory"
    /// Whether the home page shows the "This Mac" card.
    static let showThisMac = "showThisMac"
    static let thisMacCollapsed = "thisMacCollapsed"
}

enum AppSettings {
    /// Call once at launch, before anything reads `UserDefaults`.
    static func registerDefaults() {
        let release = AutoReleaser.Policy.default
        UserDefaults.standard.register(defaults: [
            UsageInterval.key: UsageInterval.defaultSeconds,
            SettingsKey.notifyFinished: true,
            SettingsKey.notifyPermission: true,
            SettingsKey.finishedThresholdSeconds: 60.0,
            SettingsKey.autoRelease: false,
            SettingsKey.autoReleaseIdleSeconds: release.minimumIdleDuration,
            SettingsKey.autoReleaseMinimumRssMb: release.minimumRssMb,
            SettingsKey.autoReleaseScope: release.scope.rawValue,
            SettingsKey.notifyAutoRelease: true,
            SettingsKey.cpuScale: CPUScale.default.rawValue,
            SettingsKey.showThisMac: true,
        ])
        let defaults = UserDefaults.standard
        if defaults.string(forKey: SettingsKey.menuBarMetrics) == nil {
            let legacy = defaults.string(forKey: SettingsKey.legacyMenuBarStyle)
            defaults.set(MenuBarSelection.encode(MenuBarSelection.migrated(fromLegacyStyle: legacy)), forKey: SettingsKey.menuBarMetrics)
        }
    }

    /// What the menu bar shows, as Settings last stored it.
    static var menuBarMetrics: Set<MenuBarMetric> {
        MenuBarSelection.decode(UserDefaults.standard.string(forKey: SettingsKey.menuBarMetrics) ?? "")
    }
}

extension AutoReleaser.Policy {
    /// The policy the Memory settings describe, or nil while it is off.
    init?(defaults: UserDefaults) {
        guard defaults.bool(forKey: SettingsKey.autoRelease) else { return nil }
        self.init(
            minimumIdleDuration: defaults.double(forKey: SettingsKey.autoReleaseIdleSeconds),
            minimumRssMb: defaults.integer(forKey: SettingsKey.autoReleaseMinimumRssMb),
            scope: AutoReleaser.Scope(rawValue: defaults.string(forKey: SettingsKey.autoReleaseScope) ?? "")
                ?? Self.default.scope
        )
    }
}
