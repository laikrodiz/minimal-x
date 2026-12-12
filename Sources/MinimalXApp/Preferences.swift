import Foundation
import MinimalXCore

/// Persists lightweight user preferences for Minimal X in standard `UserDefaults`.
@MainActor
final class MinimalXPreferences {
    private enum Keys {
        // The former sidebar button persisted its open state. Start the new menu
        // with a full-width feed and remember subsequent choices in View.
        static let minimalModeEnabled = "minimalModeWithAccountMenu"
        static let hideInlineComposer = "hideInlineComposer"
        static let webInspectorEnabled = "webInspectorEnabled"
        static let appearance = "appearance"
        static let didSeedV1DarkCookie = "didSeedV1DarkCookie"
        static let windowSession = "windowSession"
        static let notificationAlertsEnabled = "notificationAlertsEnabled"
        static let nativeMenusEnabled = "nativeMenusEnabled"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var minimalModeEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.minimalModeEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.minimalModeEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.minimalModeEnabled)
        }
    }

    var hideInlineComposer: Bool {
        get {
            if defaults.object(forKey: Keys.hideInlineComposer) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.hideInlineComposer)
        }
        set {
            defaults.set(newValue, forKey: Keys.hideInlineComposer)
        }
    }

    var appearance: MinimalXAppearance {
        get {
            guard let raw = defaults.string(forKey: Keys.appearance),
                  let parsed = MinimalXAppearance(rawValue: raw) else {
                return MinimalXAppearance.defaultAppearance
            }
            return parsed
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.appearance)
        }
    }

    /// Windows open at the last quit (main window first), reopened on the next launch.
    var windowSession: [MinimalXWindowSnapshot] {
        get { MinimalXWindowSession.decode(defaults.data(forKey: Keys.windowSession)) }
        set { defaults.set(MinimalXWindowSession.encode(newValue), forKey: Keys.windowSession) }
    }

    var didSeedV1DarkCookie: Bool {
        get { defaults.bool(forKey: Keys.didSeedV1DarkCookie) }
        set { defaults.set(newValue, forKey: Keys.didSeedV1DarkCookie) }
    }

    var notificationAlertsEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.notificationAlertsEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.notificationAlertsEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.notificationAlertsEnabled)
        }
    }

    /// A post's ⋯ and Repost menus open as native menus (on unless turned off).
    var nativeMenusEnabled: Bool {
        get { defaults.object(forKey: Keys.nativeMenusEnabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.nativeMenusEnabled) }
    }

    var webInspectorEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.webInspectorEnabled) == nil {
                #if DEBUG
                return true
                #else
                return false
                #endif
            }
            return defaults.bool(forKey: Keys.webInspectorEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.webInspectorEnabled)
        }
    }
}

extension Notification.Name {
    /// Posted when View > Native Post Menus changes; every column updates its pages.
    static let minimalXNativeMenusDidChange = Notification.Name("local.minimalx.nativeMenusDidChange")
}
