import SwiftUI

/// Sign-in and initial server connection view.
/// Authenticates against the backend with username & password and persists
/// a per-user session token so each user sees only their own downloaded music.
public struct LoginView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accentOption) private var accentOption
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var isShowingPassword: Bool = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case serverUrl, username, password
    }

    public init() {}

    private var canSubmit: Bool {
        !appState.isSigningIn
            && !appState.serverConfig.backendUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xl) {
                // Header
                VStack(spacing: Spacing.md) {
                    AppLogoView(size: 84)

                    Text("Welcome to MusicLab")
                        .font(.title.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)

                    Text("Sign in to download music and view your personal library queue.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Spacing.lg)
                }
                .padding(.top, Spacing.xl)

                // Server + Credentials card
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    field(label: "Backend URL (Tailscale or LAN)") {
                        TextField("http://your-backend-host:3001", text: $appState.serverConfig.backendUrl)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                            .submitLabel(.next)
                            .focused($focusedField, equals: .serverUrl)
                            .onSubmit {
                                focusedField = .username
                            }
                    }

                    Divider()

                    field(label: "Username") {
                        TextField("Enter username", text: $username)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .textContentType(.username)
                            .submitLabel(.next)
                            .focused($focusedField, equals: .username)
                            .onSubmit {
                                focusedField = .password
                            }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        HStack {
                            Text("Password")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Button {
                                isShowingPassword.toggle()
                            } label: {
                                Image(systemName: isShowingPassword ? "eye.slash" : "eye")
                                    .font(.caption)
                                    .foregroundStyle(accentOption.color)
                            }
                            .accessibilityLabel(isShowingPassword ? "Hide password" : "Show password")
                        }

                        Group {
                            if isShowingPassword {
                                TextField("Enter password", text: $password)
                                    .textInputAutocapitalization(.never)
                                    .disableAutocorrection(true)
                            } else {
                                SecureField("Enter password", text: $password)
                            }
                        }
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($focusedField, equals: .password)
                        .onSubmit {
                            attemptSignIn()
                        }
                    }

                    if let errorMessage = appState.authErrorMessage, !errorMessage.isEmpty {
                        Divider()
                        HStack(alignment: .top, spacing: Spacing.sm) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.error)
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(Theme.error)
                            Spacer()
                        }
                    }
                }
                .padding(Spacing.lg)
                .cardSurface(cornerRadius: CornerRadius.lg)
                .padding(.horizontal, Spacing.lg)

                // Sign in button
                Button {
                    attemptSignIn()
                } label: {
                    HStack(spacing: Spacing.sm) {
                        if appState.isSigningIn {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                            Text("Signing In…")
                        } else {
                            Image(systemName: "person.badge.key.fill")
                            Text("Sign In")
                        }
                    }
                }
                .buttonStyle(MusicButtonStyle(.primary))
                .disabled(!canSubmit)
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, Spacing.xl)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .onAppear {
            if username.isEmpty && !appState.authUsername.isEmpty {
                username = appState.authUsername
            }
            if appState.serverConfig.backendUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                focusedField = .serverUrl
            } else if username.isEmpty {
                focusedField = .username
            } else {
                focusedField = .password
            }
        }
    }

    private func attemptSignIn() {
        guard canSubmit else { return }
        let enteredUrl = appState.serverConfig.backendUrl
        let enteredUser = username
        let enteredPass = password
        Task {
            let success = await appState.signIn(
                backendUrl: enteredUrl,
                username: enteredUser,
                password: enteredPass
            )
            if success {
                password = ""
            }
        }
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

public typealias OnboardingView = LoginView
