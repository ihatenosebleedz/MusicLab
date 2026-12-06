import SwiftUI

/// First-run setup. Collects backend connection details and only
/// advances once the backend is verified reachable.
public struct OnboardingView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accentOption) private var accentOption
    @State private var isShowingToken: Bool = false
    
    public init() {}
    
    public var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xl) {
                // Header
                VStack(spacing: Spacing.md) {
                    AppLogoView(size: 84)
                    
                    Text("Welcome to MusicLab")
                        .font(.title.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                    
                    Text("Connect to your backend to search and download from Apple Music.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Spacing.lg)
                }
                .padding(.top, Spacing.xl)
                
                // Connection fields
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    field(label: "Backend URL (Tailscale or LAN)") {
                        TextField("http://your-backend-host:3000", text: $appState.serverConfig.backendUrl)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                            .submitLabel(.next)
                    }

                    Divider()
                    
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        HStack {
                            Text("API Bearer Token")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Button {
                                isShowingToken.toggle()
                            } label: {
                                Image(systemName: isShowingToken ? "eye.slash" : "eye")
                                    .font(.caption)
                                    .foregroundStyle(accentOption.color)
                            }
                            .accessibilityLabel(isShowingToken ? "Hide bearer token" : "Show bearer token")
                        }
                        
                        if isShowingToken {
                            TextField("Enter 32+ character bearer token", text: $appState.serverConfig.bearerToken)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                                .submitLabel(.go)
                                .onSubmit {
                                    appState.testAndCompleteOnboarding()
                                }
                        } else {
                            SecureField("Enter 32+ character bearer token", text: $appState.serverConfig.bearerToken)
                                .submitLabel(.go)
                                .onSubmit {
                                    appState.testAndCompleteOnboarding()
                                }
                        }
                    }

                    Divider()
                    
                    // Status
                    HStack(spacing: Spacing.sm) {
                        if appState.isCheckingServer {
                            ProgressView().tint(Theme.info)
                            Text("Checking connection…")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.info)
                        } else if appState.isServerOnline {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Theme.success)
                            Text(appState.serverStatusMessage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.success)
                        } else {
                            Image(systemName: "info.circle")
                                .foregroundStyle(Theme.textSecondary)
                            Text(appState.serverStatusMessage)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                    }
                }
                .padding(Spacing.lg)
                .cardSurface(cornerRadius: CornerRadius.lg)
                .padding(.horizontal, Spacing.lg)
                
                // Actions
                VStack(spacing: Spacing.sm) {
                    Button {
                        appState.testAndCompleteOnboarding()
                    } label: {
                        Text(appState.isCheckingServer ? "Testing…" : "Test & Continue")
                    }
                    .buttonStyle(MusicButtonStyle(.primary))
                    .disabled(appState.isCheckingServer || appState.serverConfig.backendUrl.isEmpty || appState.serverConfig.bearerToken.isEmpty)
                    
                    Button {
                        appState.skipOnboarding()
                    } label: {
                        Text("Set up later in Settings")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, Spacing.xl)
            }
        }
        .background(Theme.background.ignoresSafeArea())
    }
    
    @ViewBuilder
    private func field<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            content()
        }
    }
}
