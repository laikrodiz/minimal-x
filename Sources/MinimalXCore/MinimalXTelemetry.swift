import Foundation

/// Reason reported by `minimal-bridge.js` explaining why minimal mode is active or inactive.
public enum MinimalXGateReason: String, Sendable, Equatable {
    case active
    case pending
    case userDisabled
    case disallowedRoute
    case authOrChallengeDetected
    case missingPrimaryColumn
    case notLoggedIn
    case unknown
}

/// Snapshot of page state reported from the isolated `.defaultClient` bridge.
public struct MinimalXPageState: Sendable, Equatable {
    public let documentID: String
    public let trigger: String
    public let url: String
    public let pathname: String
    public let minimalRequested: Bool
    public let minimalActive: Bool
    public let reason: MinimalXGateReason
    public let hasPrimaryColumn: Bool
    public let hasLoggedInMarker: Bool
    public let hasSignedOutMarker: Bool
    public let authOrChallengeDetected: Bool
    public let hasOpenDialog: Bool
    public let atTop: Bool
    public let tweetCount: Int
    public let composerHidden: Bool
    public let composerIncludesPostButton: Bool
    public let composerStopReason: String
    public let composerDepth: Int
    public let adoptedStyleSheetApplied: Bool
    public let primaryX: Int
    public let primaryWidth: Int
    public let viewportWidth: Int

    public init(
        documentID: String = "",
        trigger: String,
        url: String,
        pathname: String,
        minimalRequested: Bool,
        minimalActive: Bool,
        reason: MinimalXGateReason,
        hasPrimaryColumn: Bool,
        hasLoggedInMarker: Bool,
        hasSignedOutMarker: Bool = false,
        authOrChallengeDetected: Bool,
        hasOpenDialog: Bool = false,
        atTop: Bool = true,
        tweetCount: Int,
        composerHidden: Bool,
        composerIncludesPostButton: Bool = false,
        composerStopReason: String = "",
        composerDepth: Int = 0,
        adoptedStyleSheetApplied: Bool,
        primaryX: Int,
        primaryWidth: Int,
        viewportWidth: Int
    ) {
        self.documentID = documentID
        self.trigger = trigger
        self.url = url
        self.pathname = pathname
        self.minimalRequested = minimalRequested
        self.minimalActive = minimalActive
        self.reason = reason
        self.hasPrimaryColumn = hasPrimaryColumn
        self.hasLoggedInMarker = hasLoggedInMarker
        self.hasSignedOutMarker = hasSignedOutMarker
        self.authOrChallengeDetected = authOrChallengeDetected
        self.hasOpenDialog = hasOpenDialog
        self.atTop = atTop
        self.tweetCount = tweetCount
        self.composerHidden = composerHidden
        self.composerIncludesPostButton = composerIncludesPostButton
        self.composerStopReason = composerStopReason
        self.composerDepth = composerDepth
        self.adoptedStyleSheetApplied = adoptedStyleSheetApplied
        self.primaryX = primaryX
        self.primaryWidth = primaryWidth
        self.viewportWidth = viewportWidth
    }

    /// Parses a plain dictionary returned from WebKit script evaluation or message handlers.
    public static func parse(from dictionary: [String: Any]) -> MinimalXPageState? {
        guard let url = dictionary["url"] as? String,
              let pathname = dictionary["pathname"] as? String else {
            return nil
        }

        let documentID = dictionary["docId"] as? String ?? ""
        let trigger = dictionary["trigger"] as? String ?? "unknown"
        let minimalRequested = dictionary["minimalRequested"] as? Bool ?? false
        let minimalActive = dictionary["minimalActive"] as? Bool ?? false
        let rawReason = dictionary["reason"] as? String ?? ""
        let reason = MinimalXGateReason(rawValue: rawReason) ?? .unknown
        let hasPrimaryColumn = dictionary["hasPrimaryColumn"] as? Bool ?? false
        let hasLoggedInMarker = dictionary["hasLoggedInMarker"] as? Bool ?? false
        let hasSignedOutMarker = dictionary["hasSignedOutMarker"] as? Bool ?? false
        let authOrChallengeDetected = dictionary["authOrChallengeDetected"] as? Bool ?? false
        let hasOpenDialog = dictionary["hasOpenDialog"] as? Bool ?? false
        let atTop = dictionary["atTop"] as? Bool ?? true
        let tweetCount = intValue(dictionary["tweetCount"]) ?? 0
        let composerHidden = dictionary["composerHidden"] as? Bool ?? false
        let composerIncludesPostButton = dictionary["composerIncludesPostButton"] as? Bool ?? false
        let composerStopReason = dictionary["composerStopReason"] as? String ?? ""
        let composerDepth = intValue(dictionary["composerDepth"]) ?? 0
        let adoptedStyleSheetApplied = dictionary["adoptedStyleSheetApplied"] as? Bool ?? false
        let primaryX = intValue(dictionary["primaryX"]) ?? 0
        let primaryWidth = intValue(dictionary["primaryWidth"]) ?? 0
        let viewportWidth = intValue(dictionary["viewportWidth"]) ?? 0

        return MinimalXPageState(
            documentID: documentID,
            trigger: trigger,
            url: url,
            pathname: pathname,
            minimalRequested: minimalRequested,
            minimalActive: minimalActive,
            reason: reason,
            hasPrimaryColumn: hasPrimaryColumn,
            hasLoggedInMarker: hasLoggedInMarker,
            hasSignedOutMarker: hasSignedOutMarker,
            authOrChallengeDetected: authOrChallengeDetected,
            hasOpenDialog: hasOpenDialog,
            atTop: atTop,
            tweetCount: tweetCount,
            composerHidden: composerHidden,
            composerIncludesPostButton: composerIncludesPostButton,
            composerStopReason: composerStopReason,
            composerDepth: composerDepth,
            adoptedStyleSheetApplied: adoptedStyleSheetApplied,
            primaryX: primaryX,
            primaryWidth: primaryWidth,
            viewportWidth: viewportWidth
        )
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let int = raw as? Int {
            return int
        }
        if let number = raw as? NSNumber {
            return number.intValue
        }
        if let double = raw as? Double {
            return Int(double.rounded())
        }
        return nil
    }
}

/// Non-intrusive banner state shown above the web view when user awareness or recovery is helpful.
public enum MinimalXBannerState: Sendable, Equatable {
    case none
    case layoutDriftOffer(String)
    case navigationError(String)
    case resourceWarning(String)
}
