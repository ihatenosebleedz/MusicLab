import SwiftUI
import MusicLabCore

public struct LibraryView: View {
    @EnvironmentObject private var appState: AppState
    
    public init() {}
    
    private var verifiedJobs: [Job] {
        appState.jobs.filter { $0.state == .completed }
    }
    
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    // Navidrome Server Status Card
                    MusicCard {
                        HStack(spacing: Spacing.md) {
                            Image(systemName: "music.note.house.fill")
                                .font(.title)
                                .foregroundStyle(Theme.accent)
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Navidrome music library")
                                    .font(.headline)
                                    .foregroundStyle(Theme.textPrimary)
                                
                                Text(appState.serverConfig.navidromeUrl)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                            }
                            
                            Spacer()
                            
                            // Honest backend connection status (not a fabricated Navidrome claim)
                            HStack(spacing: 4) {
                                if appState.isCheckingServer {
                                    ProgressView().tint(Theme.info)
                                    Text("checking")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.info)
                                } else if appState.isServerOnline {
                                    Circle()
                                        .fill(Theme.success)
                                        .frame(width: 8, height: 8)
                                    Text("connected")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.success)
                                } else {
                                    Circle()
                                        .fill(Theme.warning)
                                        .frame(width: 8, height: 8)
                                    Text("offline")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.warning)
                                }
                            }
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, 4)
                            .tintedGlass(
                                (appState.isServerOnline && !appState.isCheckingServer
                                    ? Theme.success.opacity(0.4)
                                    : Theme.warning.opacity(0.4)),
                                in: Capsule()
                            )
                        }
                        
                        Divider()
                            .padding(.vertical, Spacing.xs)
                        
                        HStack {
                            Text("verified via backend → OpenSubsonic")
                                .font(.caption)
                                .foregroundStyle(Theme.textTertiary)
                            
                            Spacer()
                            
                            if let navidromeUrl = URL(string: appState.serverConfig.navidromeUrl), !appState.serverConfig.navidromeUrl.isEmpty {
                                Link(destination: navidromeUrl) {
                                    HStack(spacing: 2) {
                                        Text("open web ui")
                                        Image(systemName: "arrow.up.right")
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                    
                    // Verified Items List
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text("verified imports (\(verifiedJobs.count))")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Theme.textPrimary)
                            .padding(.horizontal)
                        
                    if verifiedJobs.isEmpty && appState.isLoadingJobs && appState.isServerOnline {
                        VStack(spacing: Spacing.sm) {
                            ForEach(0..<3, id: \.self) { _ in
                                MusicCard {
                                    SkeletonMediaRow()
                                }
                            }
                        }
                        .padding(.horizontal)
                    } else if verifiedJobs.isEmpty {
                        if !appState.isServerOnline {
                                EmptyStateView(
                                    iconName: "server.rack",
                                    title: "not connected",
                                    message: "connect to your server in settings to see your library and verified imports.",
                                    actionTitle: "configure connection",
                                    action: {
                                        appState.selectedTab = .settings
                                    }
                                )
                            } else {
                                EmptyStateView(
                                    iconName: "music.note.list",
                                    title: "no verified imports yet",
                                    message: "when a download finishes and is confirmed in Navidrome, it'll show up here.",
                                    actionTitle: "go to search",
                                    action: {
                                        appState.selectedTab = .search
                                    }
                                )
                            }
                        } else {
                            VStack(spacing: Spacing.sm) {
                                ForEach(verifiedJobs) { job in
                                    NavigationLink(destination: JobDetailView(job: job)) {
                                        MusicCard {
                                            HStack(spacing: Spacing.md) {
                                                RoundedRectangle(cornerRadius: CornerRadius.sm)
                                                    .fill(Theme.accentGradient)
                                                    .frame(width: 50, height: 50)
                                                    .overlay(
                                                        Image(systemName: "checkmark.shield.fill")
                                                            .foregroundStyle(.white)
                                                    )
                                                
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(job.name)
                                                        .font(.body.weight(.semibold))
                                                        .foregroundStyle(Theme.textPrimary)
                                                        .lineLimit(1)
                                                    
                                                    HStack(spacing: Spacing.xs) {
                                                        Text("verified in Navidrome")
                                                            .font(.caption)
                                                            .foregroundStyle(Theme.success)
                                                        
                                                        if let matches = job.navidrome?.matches, matches > 0 {
                                                            Text("• \(matches) tracks")
                                                                .font(.caption)
                                                                .foregroundStyle(Theme.textSecondary)
                                                        }
                                                    }
                                                    
                                                    if let finished = job.finishedAt {
                                                        Text("completed \(finished.formatted(date: .abbreviated, time: .shortened))")
                                                            .font(.caption2)
                                                            .foregroundStyle(Theme.textTertiary)
                                                    }
                                                }
                                                
                                                Spacer()
                                                
                                                Image(systemName: "chevron.right")
                                                    .font(.caption)
                                                    .foregroundStyle(Theme.textTertiary)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }
                .padding(.vertical)
            }
            .background(Theme.background)
            .navigationTitle("library")
        }
    }
}
