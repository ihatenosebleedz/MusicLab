import SwiftUI
import MusicLabCore

public struct StatusBadgeView: View {
    public let state: JobState
    @Environment(\.accentOption) private var accentOption
    
    public init(state: JobState) {
        self.state = state
    }
    
    public var body: some View {
        let badgeColor = state.color(accent: accentOption)
        HStack(spacing: Spacing.xs) {
            Image(systemName: state.iconName)
                .font(.system(size: 11, weight: .semibold))
            
            Text(state.displayName)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .foregroundStyle(badgeColor)
        .tintedGlass(badgeColor.opacity(0.6), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(state.displayName)")
    }
}
