import Foundation

// MARK: - Monitor Settings

public struct MonitorSettings: Codable, Sendable {
    public let top10Enabled: Bool
    public let manualEnabled: Bool
    public let checkIntervalMinutes: Int
    public let lastCheckAt: String?
    public let nextCheckAt: String?
    public let storefront: String
    public let updatedAt: String?

    public init(
        top10Enabled: Bool = false,
        manualEnabled: Bool = false,
        checkIntervalMinutes: Int = 360,
        lastCheckAt: String? = nil,
        nextCheckAt: String? = nil,
        storefront: String = "us",
        updatedAt: String? = nil
    ) {
        self.top10Enabled = top10Enabled
        self.manualEnabled = manualEnabled
        self.checkIntervalMinutes = checkIntervalMinutes
        self.lastCheckAt = lastCheckAt
        self.nextCheckAt = nextCheckAt
        self.storefront = storefront
        self.updatedAt = updatedAt
    }
}

public struct MonitorSettingsUpdate: Codable, Sendable {
    public var top10Enabled: Bool?
    public var manualEnabled: Bool?
    public var checkIntervalMinutes: Int?

    public init(top10Enabled: Bool? = nil, manualEnabled: Bool? = nil, checkIntervalMinutes: Int? = nil) {
        self.top10Enabled = top10Enabled
        self.manualEnabled = manualEnabled
        self.checkIntervalMinutes = checkIntervalMinutes
    }
}

// MARK: - Monitor Artist

public struct MonitorArtist: Codable, Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let source: String        // "auto" | "manual"
    public let rank: Int?
    public let scrobbleCount: Int
    public let appleMusicId: String?
    public let appleMusicName: String?
    public let appleMusicConfidence: Double?
    public let appleMusicResolvedAt: String?
    public let enabled: Bool
    public let addedAt: String?
    public let updatedAt: String?

    public var isAuto: Bool { source == "auto" }
    public var isManual: Bool { source == "manual" }

    /// True when an Apple Music ID has been successfully resolved.
    public var isResolved: Bool { appleMusicId != nil }

    /// Display confidence as a percentage string.
    public var confidenceString: String? {
        guard let c = appleMusicConfidence, c > 0 else { return nil }
        return "\(Int(c * 100))%"
    }
}

public struct MonitorArtistsResponse: Codable, Sendable {
    public let artists: [MonitorArtist]
}

public struct MonitorTop10Artist: Codable, Sendable {
    public let name: String
    public let rank: Int
    public let allTimeScrobbles: Int
    public let recentScrobbles: Int
    public let score: Double
}

public struct MonitorTop10Response: Codable, Sendable {
    public let artists: [MonitorTop10Artist]
}

public struct AddMonitorArtistRequest: Codable, Sendable {
    public let name: String
    public let appleMusicId: String?
    public let appleMusicName: String?

    public init(name: String, appleMusicId: String? = nil, appleMusicName: String? = nil) {
        self.name = name
        self.appleMusicId = appleMusicId
        self.appleMusicName = appleMusicName
    }
}

public struct AddMonitorArtistResponse: Codable, Sendable {
    public let artist: MonitorArtist
}

// MARK: - Monitor Release

public struct MonitorRelease: Codable, Identifiable, Sendable, Hashable {
    public let id: String
    public let artistId: String
    public let artistName: String
    public let checkId: String?
    public let changeType: String    // new_album | new_single | new_ep | tracks_added | now_available
    public let albumId: String
    public let albumName: String
    public let albumArtworkUrl: String?
    public let albumReleaseDate: String?
    public let albumTrackCount: Int?
    public let changeDetail: String?
    public let appleMusicUrl: String?
    public let detectedAt: String
    public let seen: Bool
    public let dismissed: Bool

    public var changeTypeDisplay: String {
        switch changeType {
        case "new_album":     return "New Album"
        case "new_single":    return "New Single"
        case "new_ep":        return "New EP"
        case "tracks_added":  return "Updated"
        case "now_available": return "Now Available"
        default:              return "Release"
        }
    }

    public var changeTypeIcon: String {
        switch changeType {
        case "new_album":     return "opticaldisc"
        case "new_single":    return "music.note"
        case "new_ep":        return "music.note.list"
        case "tracks_added":  return "plus.circle"
        case "now_available": return "checkmark.seal"
        default:              return "sparkles"
        }
    }

    public var changeTypeColor: String {
        switch changeType {
        case "new_album":     return "accent"
        case "new_single":    return "blue"
        case "new_ep":        return "purple"
        case "tracks_added":  return "orange"
        case "now_available": return "green"
        default:              return "accent"
        }
    }
}

public struct MonitorReleasesResponse: Codable, Sendable {
    public let releases: [MonitorRelease]
}

// MARK: - Monitor Status

public struct MonitorStatusCheck: Codable, Sendable {
    public let id: String
    public let startedAt: String?
    public let finishedAt: String?
    public let status: String   // running | completed | failed
    public let artistsChecked: Int?
    public let releasesDetected: Int?
}

public struct MonitorStatusArtists: Codable, Sendable {
    public let total: Int
    public let active: Int
    public let auto: Int
    public let manual: Int
}

public struct MonitorStatusMonitoring: Codable, Sendable {
    public let active: Bool
    public let top10Enabled: Bool
    public let manualEnabled: Bool
    public let checkIntervalMinutes: Int
    public let storefront: String
}

public struct MonitorStatus: Codable, Sendable {
    public let monitoring: MonitorStatusMonitoring
    public let artists: MonitorStatusArtists
    public let lastCheck: MonitorStatusCheck?
    public let nextCheckAt: String?
}

// MARK: - Check Trigger

public struct MonitorCheckResult: Codable, Sendable {
    public let checkId: String
    public let alreadyRunning: Bool
    public let message: String?
}

public struct MonitorCheckStatus: Codable, Sendable {
    public let id: String
    public let startedAt: String?
    public let finishedAt: String?
    public let status: String   // running | completed | failed
    public let artistsChecked: Int?
    public let releasesDetected: Int?
    public let errorMessage: String?
}

// MARK: - Interval Options

public enum MonitorCheckInterval: Int, CaseIterable, Identifiable, Sendable {
    case manual    = 0
    case hourly    = 60
    case every3h   = 180
    case every6h   = 360
    case every12h  = 720
    case daily     = 1440

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .manual:   return "Manual only"
        case .hourly:   return "Every hour"
        case .every3h:  return "Every 3 hours"
        case .every6h:  return "Every 6 hours"
        case .every12h: return "Every 12 hours"
        case .daily:    return "Every 24 hours"
        }
    }
}
