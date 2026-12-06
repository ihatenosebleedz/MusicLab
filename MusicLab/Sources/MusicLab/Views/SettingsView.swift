import SwiftUI

public struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var isShowingToken: Bool = false
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            Form {
                // Section: Backend Connection
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("backend url (Tailscale or LAN)")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        
                        TextField("http://your-backend-host:3000", text: $appState.serverConfig.backendUrl)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                    }
                    
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        HStack {
                            Text("api bearer token")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Button {
                                isShowingToken.toggle()
                            } label: {
                                Image(systemName: isShowingToken ? "eye.slash" : "eye")
                                    .font(.caption)
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        
                        if isShowingToken {
                            TextField("enter 32+ character bearer token", text: $appState.serverConfig.bearerToken)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                        } else {
                            SecureField("enter 32+ character bearer token", text: $appState.serverConfig.bearerToken)
                        }
                    }
                    
                    // Connection Status & Test Button
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("status:")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            Text(appState.serverStatusMessage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(appState.isServerOnline ? Theme.success : Theme.warning)
                        }
                        
                        Spacer()
                        
                        Button {
                            appState.testServerConnection()
                        } label: {
                            if appState.isCheckingServer {
                                ProgressView()
                                    .tint(Theme.accent)
                            } else {
                                Text("test connection")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, Spacing.sm)
                                    .padding(.vertical, Spacing.xs)
                                    .tintedGlass(Theme.accent.opacity(0.85), in: Capsule())
                            }
                        }
                        .disabled(appState.isCheckingServer)
                    }
                    .padding(.vertical, 2)
                    
                } header: {
                    Text("backend server")
                } footer: {
                    Text("the backend orchestrates amdl and serves REST requests over your network.")
                }
                
                // Section: Download Destination
                Section {
                    if appState.destinations.isEmpty {
                        Text(appState.isServerOnline
                             ? "no destinations are configured on the server."
                             : "connect to the backend to load destinations.")
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Picker("save downloads to", selection: Binding(
                            get: { appState.selectedDestinationId },
                            set: { appState.setDestination($0) }
                        )) {
                            Text("server default").tag(String?.none)
                            ForEach(appState.destinations) { destination in
                                Text(destination.isDefault ? "\(destination.id) (default)" : destination.id)
                                    .tag(String?.some(destination.id))
                            }
                        }
                    }
                } header: {
                    Text("download destination")
                } footer: {
                    Text("which library on the server receives imports. \"server default\" uses the server's configured destination.")
                }
                
                // Section: Navidrome Music Server
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Navidrome server url")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        
                        TextField("https://your-navidrome-host:4533", text: $appState.serverConfig.navidromeUrl)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                    }
                } header: {
                    Text("Navidrome server")
                } footer: {
                    Text("Navidrome monitors your music folder. the app checks that finished downloads show up in OpenSubsonic.")
                }
                
                // Section: Appearance (accent picker)
                Section {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text(appState.accentOption.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)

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
                    Text("appearance")
                } footer: {
                    Text("sets the accent used for buttons, highlights, and gradients.")
                }

                // Section: Notifications
                Section {
                    Toggle("completion notifications", isOn: Binding(
                        get: { appState.notifyOnCompletion },
                        set: { appState.setNotifyOnCompletion($0) }
                    ))
                } header: {
                    Text("notifications")
                } footer: {
                    Text("sends an alert when a download finishes.")
                }

                // Section: System Architecture Info
                Section("infrastructure summary") {
                    LabeledContent("downloader cli", value: "amdl")
                    LabeledContent("download destination", value: appState.selectedDestinationLabel)
                    LabeledContent("sidecar files", value: "cover art + .lrc lyrics")
                    LabeledContent("verification mode", value: "OpenSubsonic polling")
                    LabeledContent("network mode", value: "lan")
                }
                
                // Section: App Metadata
                Section {
                    HStack(spacing: Spacing.md) {
                        AppLogoView(size: 54)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("musiclab")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("version 1.0.0")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .padding(.vertical, Spacing.xs)
                    
                    LabeledContent("toolchain", value: "xtool (Linux / Darwin SDK 27.1)")
                    
                    Button("save configuration") {
                        appState.saveConfig()
                    }
                    .foregroundStyle(Theme.accent)
                } header: {
                    Text("about")
                }
            }
            .navigationTitle("settings")
        }
    }
}
