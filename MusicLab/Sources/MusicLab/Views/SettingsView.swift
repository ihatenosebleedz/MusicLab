import SwiftUI

public struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accentOption) private var accentOption
    @Environment(\.openURL) private var openURL
    @State private var isShowingToken: Bool = false
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            Form {
                // Section: Backend Connection
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Backend URL (Tailscale or LAN)")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        
                        TextField("http://your-backend-host:3000", text: $appState.serverConfig.backendUrl)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                            .submitLabel(.go)
                            .onSubmit {
                                appState.testServerConnection()
                            }
                            .onChange(of: appState.serverConfig.backendUrl) { _, _ in
                                appState.persistDraftConfig()
                            }
                    }
                    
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
                                    appState.testServerConnection()
                                }
                                .onChange(of: appState.serverConfig.bearerToken) { _, _ in
                                    appState.persistDraftConfig()
                                }
                        } else {
                            SecureField("Enter 32+ character bearer token", text: $appState.serverConfig.bearerToken)
                                .submitLabel(.go)
                                .onSubmit {
                                    appState.testServerConnection()
                                }
                                .onChange(of: appState.serverConfig.bearerToken) { _, _ in
                                    appState.persistDraftConfig()
                                }
                        }
                    }
                    
                    // Connection Status & Test Button
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: Spacing.xs) {
                                Circle()
                                    .fill(appState.isCheckingServer ? Theme.info : (appState.isServerOnline ? Theme.success : Theme.warning))
                                    .frame(width: 8, height: 8)
                                Text(appState.isCheckingServer ? "Checking..." : (appState.isServerOnline ? "Connected" : "Offline"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.textPrimary)
                            }
                            Text(appState.serverStatusMessage)
                                .font(.caption2)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                        
                        Spacer()
                        
                        Button {
                            appState.testServerConnection()
                        } label: {
                            if appState.isCheckingServer {
                                ProgressView()
                                    .tint(accentOption.color)
                            } else {
                                Text("Test Connection")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, Spacing.sm)
                                    .padding(.vertical, Spacing.xs)
                                    .tintedGlass(accentOption.color.opacity(0.85), in: Capsule())
                            }
                        }
                        .disabled(appState.isCheckingServer)
                    }
                    .padding(.vertical, 2)
                    
                } header: {
                    Text("Backend Server")
                } footer: {
                    Text("Connects over Tailscale or LAN to submit and monitor downloads. Changes save automatically.")
                }
                
                // Section: Download Destination
                Section {
                    if appState.destinations.isEmpty {
                        Text(appState.isServerOnline
                             ? "No destinations are configured on the server."
                             : "Connect to the backend to load destinations.")
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Picker("Save downloads to", selection: Binding(
                            get: { appState.selectedDestinationId },
                            set: { appState.setDestination($0) }
                        )) {
                            Text("Server Default").tag(String?.none)
                            ForEach(appState.destinations) { destination in
                                Text(destination.isDefault ? "\(destination.id) (Default)" : destination.id)
                                    .tag(String?.some(destination.id))
                            }
                        }
                    }
                } header: {
                    Text("Download Destination")
                } footer: {
                    Text("Which library on the server receives imports. \"Server Default\" uses the server's configured destination.")
                }
                
                // Section: Appearance (accent picker)
                Section {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text(appState.accentOption.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accentOption.color)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Spacing.md) {
                                ForEach(AccentOption.allCases) { option in
                                    Button {
                                        appState.setAccent(option)
                                    } label: {
                                        ZStack {
                                            Circle()
                                                .fill(option.gradient)
                                            if appState.accentOption == option {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 14, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
                                            }
                                        }
                                        .frame(width: 36, height: 36)
                                        .overlay(
                                            Circle().strokeBorder(
                                                appState.accentOption == option
                                                    ? Theme.textPrimary
                                                    : Color.clear,
                                                lineWidth: 2
                                            )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(option.label)
                                    .accessibilityValue(appState.accentOption == option ? "selected" : "")
                                }
                            }
                        }
                    }
                    .padding(.vertical, Spacing.xs)
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("Sets the accent used for buttons, highlights, and gradients.")
                }

                // Section: Notifications
                Section {
                    Toggle("Completion Notifications", isOn: Binding(
                        get: { appState.notifyOnCompletion },
                        set: { appState.setNotifyOnCompletion($0) }
                    ))
                    #if os(iOS)
                    if appState.isNotificationSystemDenied {
                        HStack {
                            Label("Blocked in iOS Settings", systemImage: "bell.slash.fill")
                                .font(.caption)
                                .foregroundStyle(Theme.warning)
                            Spacer()
                            Button("Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    openURL(url)
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accentOption.color)
                        }
                    }
                    #endif
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("Sends an alert when a download completes or fails, including while the app is open.")
                }

                // Section: Developer
                Section {
                    Toggle("Dev Mode", isOn: Binding(
                        get: { appState.devMode },
                        set: { appState.setDevMode($0) }
                    ))
                } header: {
                    Text("Developer")
                } footer: {
                    Text("Shows execution logs on job details.")
                }

                // Section: App Metadata
                Section {
                    HStack(spacing: Spacing.md) {
                        AppLogoView(size: 54)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.1.0"
                            Text("MusicLab")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Version \(appVersion)")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .padding(.vertical, Spacing.xs)
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
        }
    }
}
