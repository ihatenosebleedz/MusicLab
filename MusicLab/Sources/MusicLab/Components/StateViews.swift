import SwiftUI

public struct EmptyStateView<Accessory: View>: View {
    public let iconName: String
    public let title: String
    public let message: String
    public let actionTitle: String?
    public let action: (() -> Void)?
    private let accessory: Accessory
    @Environment(\.accentOption) private var accentOption
    
    public init(
        iconName: String,
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.iconName = iconName
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
        self.accessory = accessory()
    }
    
    public var body: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: iconName)
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(Theme.textSecondary)
                .padding(.bottom, Spacing.xs)
            
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
            
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.xl)
            
            if let actionTitle = actionTitle, let action = action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, Spacing.lg)
                        .padding(.vertical, Spacing.sm)
                        .foregroundStyle(.white)
                        .tintedGlass(accentOption.color.opacity(0.85), in: Capsule())
                }
                .padding(.top, Spacing.sm)
            }

            accessory
                .padding(.top, Spacing.xs)
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public extension EmptyStateView where Accessory == EmptyView {
    init(
        iconName: String,
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.init(
            iconName: iconName,
            title: title,
            message: message,
            actionTitle: actionTitle,
            action: action
        ) {
            EmptyView()
        }
    }
}

public struct LoadingStateView: View {
    public let message: String
    @Environment(\.accentOption) private var accentOption
    
    public init(message: String = "Loading...") {
        self.message = message
    }
    
    public var body: some View {
        VStack(spacing: Spacing.md) {
            ProgressView()
                .scaleEffect(1.2)
                .tint(accentOption.color)
            
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public struct ErrorBannerView: View {
    public let title: String
    public let message: String
    public let retryAction: (() -> Void)?
    
    public init(
        title: String = "Connection Error",
        message: String,
        retryAction: (() -> Void)? = nil
    ) {
        self.title = title
        self.message = message
        self.retryAction = retryAction
    }
    
    public var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.error)
                .font(.title3)
            
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            
            Spacer()
            
            if let retryAction = retryAction {
                Button(action: retryAction) {
                    Text("Retry")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.error)
                        .padding(.horizontal, Spacing.sm)
                        .padding(.vertical, Spacing.xs)
                        .tintedGlass(Theme.error.opacity(0.3), in: Capsule())
                }
            }
        }
        .padding(Spacing.md)
        .tintedGlass(Theme.error.opacity(0.4), in: RoundedRectangle(cornerRadius: CornerRadius.md, style: .continuous))
    }
}

public struct BackendUnavailableCard: View {
    public let serverUrl: String
    public let onSettingsTapped: () -> Void
    @Environment(\.accentOption) private var accentOption
    
    public init(serverUrl: String, onSettingsTapped: @escaping () -> Void) {
        self.serverUrl = serverUrl
        self.onSettingsTapped = onSettingsTapped
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "server.rack")
                    .foregroundStyle(Theme.warning)
                
                Text("Backend Host Offline")
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                
                Spacer()
                
                Text("Offline")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.warning)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, 2)
                    .tintedGlass(Theme.warning.opacity(0.4), in: Capsule())
            }
            
            Text("Can't reach the downloader backend at \(serverUrl). Check Tailscale and your settings.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
            
            Button(action: onSettingsTapped) {
                HStack(spacing: Spacing.xs) {
                    Text("Configure Connection")
                    Image(systemName: "arrow.right")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accentOption.color)
            }
            .padding(.top, Spacing.xs)
        }
        .padding(Spacing.md)
        .tintedGlass(Theme.warning.opacity(0.4), in: RoundedRectangle(cornerRadius: CornerRadius.md, style: .continuous))
    }
}
