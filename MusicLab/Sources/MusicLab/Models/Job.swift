import SwiftUI
import MusicLabCore

extension JobState {
    public func color(accent: AccentOption) -> Color {
        switch self {
        case .queued: return Theme.queued
        case .resolving: return Theme.info
        case .downloading: return accent.color
        case .processing: return Theme.warning
        case .waitingForNavidrome: return Theme.info
        case .verifying: return Theme.info
        case .completed: return Theme.success
        case .failed: return Theme.error
        case .cancelled: return Theme.textSecondary
        }
    }

    public var color: Color {
        color(accent: Theme.currentAccent)
    }
}
