import SwiftUI
import Combine
import MusicLabCore
#if canImport(UserNotifications)
@preconcurrency import UserNotifications
#endif
#if os(iOS)
import UIKit
@preconcurrency import BackgroundTasks
#endif

public struct ArtistPromptData: Identifiable, Sendable {
    public let id: String
    public let name: String
    
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// A catalog search requested by a deep link. The unique `id` lets the UI
/// consume each request exactly once, even if it arrives before `SearchView`
/// is on screen.
public struct PendingSearchRequest: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let term: String

    public init(term: String) {
        self.id = UUID()
        self.term = term
    }
}

public struct JobDisplayMetadata: Sendable, Equatable {
    public let title: String
    public let artistName: String?
    public let albumName: String?
    public let artworkUrl: String?

    public init(
        title: String,
        artistName: String? = nil,
        albumName: String? = nil,
        artworkUrl: String? = nil
    ) {
        self.title = title
        self.artistName = artistName
        self.albumName = albumName
        self.artworkUrl = artworkUrl
    }
}

public enum AppTab: Int, CaseIterable, Identifiable {
    case search = 0
    case queue = 1
    case settings = 2
    
    public var id: Int { rawValue }
    
    public var title: String {
        switch self {
        case .search: return "Download"
        case .queue: return "Queue"
        case .settings: return "Settings"
        }
    }
    
    public var iconName: String {
        switch self {
        case .search: return "arrow.down.circle"
        case .queue: return "list.bullet"
        case .settings: return "gearshape"
        }
    }
}

#if canImport(UserNotifications)
/// Presents completion/failure banners even when MusicLab is active in the
/// foreground and navigates to the Queue tab when a user taps a notification.
private final class NotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    nonisolated(unsafe) weak var appState: AppState?

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let state = appState
        Task { @MainActor in
            state?.selectedTab = .queue
            await state?.refreshJobsFromBackend()
        }
        completionHandler()
    }
}
#endif

#if os(iOS)
/// Thread-safe holder around `UIApplication.beginBackgroundTask` so expiration
/// callbacks from iOS always end the task synchronously without actor hops.
private final class BackgroundTaskHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var taskId: UIBackgroundTaskIdentifier = .invalid

    @MainActor
    func begin(name: String, onExpire: @escaping @Sendable () -> Void) {
        end()
        let id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            onExpire()
            self?.end()
        }
        lock.lock()
        taskId = id
        lock.unlock()
    }

    func end() {
        lock.lock()
        let current = taskId
        taskId = .invalid
        lock.unlock()
        guard current != .invalid else { return }
        DispatchQueue.main.async {
            UIApplication.shared.endBackgroundTask(current)
        }
    }
}
#endif

@MainActor
public final class AppState: ObservableObject {
    public static let backgroundRefreshTaskIdentifier = "com.nbz.MusicLab.refresh"
    public private(set) weak static var activeInstance: AppState?

    @Published public var selectedTab: AppTab = .search
    @Published public var jobs: [Job] = []
    @Published public var isLoadingJobs: Bool = false
    @Published public var serverConfig: ServerConfig = .default
    @Published public var isServerOnline: Bool = false
    @Published public var isCheckingServer: Bool = false
    @Published public var serverStatusMessage: String = "Not connected"
    @Published public var isSubmitting: Bool = false
    @Published public var submittingTrackIds: Set<String> = []
    /// Import destinations advertised by the server (`GET /destinations`).
    @Published public var destinations: [BackendDestination] = []
    /// The destination id imports should use. `nil` => server default.
    @Published public var selectedDestinationId: String? = nil
    private let keychain = KeychainService()
    private var pollTimer: Timer?
    private var dismissedJobIds: Set<String> = []
    private var consecutivePollFailures: Int = 0
    private var isAppInBackground: Bool = false
    private var backgroundPollTask: Task<Void, Never>? = nil
    #if os(iOS)
    private let backgroundTaskHolder = BackgroundTaskHolder()
    #endif
    
    // Notifications & Developer Options
    @Published public var notifyOnCompletion: Bool = true
    @Published public var isNotificationSystemDenied: Bool = false
    @Published public var devMode: Bool = false
    @Published public var artistPromptItem: ArtistPromptData? = nil
    private var notifiedJobIds: Set<String> = []
    private var trackedActiveJobIds: Set<String> = []
    private var previousJobStates: [String: JobState] = [:]
    @Published public private(set) var resolvedJobMetadata: [String: JobDisplayMetadata] = [:]
    private var resolvingJobMetadataIds: Set<String> = []
    private var failedJobMetadataIds: Set<String> = []
    #if canImport(UserNotifications)
    private let notificationDelegate = NotificationCenterDelegate()
    #endif
    
    // Search state
    @Published public var searchQuery: String = ""
    @Published public var selectedCatalogFilter: CatalogType? = nil
    @Published public var searchResults: [CatalogItem] = []
    @Published public var isSearching: Bool = false
    @Published public var searchErrorMessage: String? = nil
    private let searchDebouncer = SearchDebouncer()
    /// Deep-linked search waiting to be consumed by `SearchView`.
    @Published public var pendingSearchRequest: PendingSearchRequest? = nil
    /// Deep-linked import URL received while signed out; submitted after login.
    private var pendingImportURL: String? = nil

    // Authentication
    @Published public var currentUser: BackendUser? = nil
    @Published public var userAvatarData: Data? = nil
    @Published public var isUpdatingAvatar: Bool = false
    @Published public var serverCanSelectDestination: Bool? = nil
    @Published public var authUsername: String = ""
    @Published public var isSigningIn: Bool = false
    @Published public var authErrorMessage: String? = nil

    public var isAuthenticated: Bool {
        currentUser != nil && !serverConfig.bearerToken.isEmpty
    }

    public var canSelectDestination: Bool {
        serverCanSelectDestination ?? (currentUser?.role == "admin")
    }

    private var effectiveSubmissionDestinationId: String? {
        canSelectDestination ? selectedDestinationId : nil
    }
    
    public enum ToastKind: Sendable {
        case success, error, info
    }
    @Published public var importFeedbackToast: String? = nil
    @Published public var importFeedbackKind: ToastKind = .success
    
    // Onboarding
    @Published public var hasCompletedOnboarding: Bool = false
    
    /// User-selected accent theme (drives `Theme.accent` app-wide).
    @Published public var accentOption: AccentOption = .musicRed
    
    private enum DefaultsKey {
        static let serverConfig = "MusicLab.ServerConfig"
        static let currentUser = "MusicLab.CurrentUser"
        static let lastUsername = "MusicLab.LastUsername"
        static let onboardingComplete = "MusicLab.OnboardingComplete"
        static let accent = "MusicLab.Accent"
        static let destination = "MusicLab.Destination"
        static let notifyOnCompletion = "MusicLab.NotificationsEnabled"
        static let notifiedJobIds = "MusicLab.NotifiedJobIds"
        static let trackedActiveJobIds = "MusicLab.TrackedActiveJobIds"
        static let devMode = "MusicLab.DevMode"
        static let dismissedJobIds = "MusicLab.DismissedJobIds"
        static let avatarVersion = "MusicLab.AvatarVersion"
    }
    
    public let authService = AppleMusicAuthService.shared
    public let previewPlayer = AudioPreviewPlayer()
    internal let musicClient = AppleMusicClient()
    private let backendClient = BackendClient()
    
    public init() {
        Self.activeInstance = self
        #if canImport(UserNotifications)
        notificationDelegate.appState = self
        UNUserNotificationCenter.current().delegate = notificationDelegate
        #endif
        // Load saved settings and active user profile first so per-user stores resolve cleanly.
        loadAccent()
        loadCurrentUser()
        loadCachedAvatarForCurrentUser()
        loadDestination()
        loadNotificationPreference()
        loadNotificationJobHistory()
        loadDevMode()
        loadDismissedJobIds()
        loadSavedConfig()
        if isAuthenticated {
            Task { await self.syncNotificationAuthorization(requestIfNotDetermined: self.notifyOnCompletion) }
        }
        if isAuthenticated && !serverConfig.backendUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            testServerConnection()
        }
        startPolling()
    }
    
    /// Applies the persisted accent so `Theme.accent` is correct before first render.
    private func loadAccent() {
        if let raw = UserDefaults.standard.string(forKey: DefaultsKey.accent),
           let option = AccentOption(rawValue: raw) {
            accentOption = option
        } else {
            accentOption = .musicRed
        }
        Theme.currentAccent = accentOption
    }
    
    /// Selects an accent, applies it app-wide, and persists the choice.
    public func setAccent(_ option: AccentOption) {
        guard option != accentOption else { return }
        accentOption = option
        Theme.currentAccent = option
        UserDefaults.standard.set(option.rawValue, forKey: DefaultsKey.accent)
    }
    
    /// The human-readable label for the current destination choice.
    public var selectedDestinationLabel: String {
        guard let id = selectedDestinationId else {
            return destinations.first(where: { $0.isDefault })?.id ?? "Server Default"
        }
        return id
    }
    
    /// Scopes UserDefaults keys to the active user so multiple logins never mix state.
    private func userScopedKey(_ base: String) -> String {
        guard let userId = currentUser?.id, !userId.isEmpty else { return base }
        return "\(base).\(userId)"
    }

    private func loadCurrentUser() {
        authUsername = UserDefaults.standard.string(forKey: DefaultsKey.lastUsername) ?? ""
        if let data = UserDefaults.standard.data(forKey: DefaultsKey.currentUser),
           let user = try? JSONDecoder().decode(BackendUser.self, from: data) {
            currentUser = user
            if authUsername.isEmpty {
                authUsername = user.username
            }
        } else {
            currentUser = nil
        }
    }

    private func saveCurrentUser(_ user: BackendUser) {
        currentUser = user
        authUsername = user.username
        UserDefaults.standard.set(user.username, forKey: DefaultsKey.lastUsername)
        if let data = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.currentUser)
        }
    }

    private func clearCurrentUser() {
        currentUser = nil
        userAvatarData = nil
        serverCanSelectDestination = nil
        UserDefaults.standard.removeObject(forKey: DefaultsKey.currentUser)
    }

    private func avatarCacheURL(for userId: String) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        return caches
            .appendingPathComponent("MusicLabAvatars", isDirectory: true)
            .appendingPathComponent("\(userId).dat")
    }

    private func loadCachedAvatarForCurrentUser() {
        guard let user = currentUser else {
            userAvatarData = nil
            return
        }
        guard user.avatarUpdatedAt != nil,
              let fileUrl = avatarCacheURL(for: user.id),
              let data = try? Data(contentsOf: fileUrl),
              !data.isEmpty else {
            userAvatarData = nil
            return
        }
        userAvatarData = data
    }

    private func saveAvatarCache(_ data: Data?, version: String?, for userId: String) {
        let versionKey = "\(DefaultsKey.avatarVersion).\(userId)"
        if let data, let version, let fileUrl = avatarCacheURL(for: userId) {
            try? FileManager.default.createDirectory(
                at: fileUrl.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: fileUrl, options: .atomic)
            UserDefaults.standard.set(version, forKey: versionKey)
            if currentUser?.id == userId {
                userAvatarData = data
            }
        } else {
            if let fileUrl = avatarCacheURL(for: userId) {
                try? FileManager.default.removeItem(at: fileUrl)
            }
            UserDefaults.standard.removeObject(forKey: versionKey)
            if currentUser?.id == userId {
                userAvatarData = nil
            }
        }
    }

    public func syncUserAvatarIfNeeded() async {
        guard isAuthenticated, let user = currentUser else {
            userAvatarData = nil
            return
        }
        guard let remoteVersion = user.avatarUpdatedAt else {
            saveAvatarCache(nil, version: nil, for: user.id)
            return
        }
        let versionKey = "\(DefaultsKey.avatarVersion).\(user.id)"
        let cachedVersion = UserDefaults.standard.string(forKey: versionKey)
        if cachedVersion == remoteVersion,
           let fileUrl = avatarCacheURL(for: user.id),
           let localData = try? Data(contentsOf: fileUrl),
           !localData.isEmpty {
            if userAvatarData != localData {
                userAvatarData = localData
            }
            return
        }
        guard isServerOnline else { return }
        do {
            if let fetched = try await backendClient.fetchAvatar(
                baseUrl: serverConfig.backendUrl,
                token: serverConfig.bearerToken,
                userId: user.id
            ) {
                saveAvatarCache(fetched, version: remoteVersion, for: user.id)
            } else {
                saveAvatarCache(nil, version: nil, for: user.id)
            }
        } catch BackendClientError.unauthorized {
            handleSessionExpired()
        } catch {
            print("[AppState] Error fetching avatar: \(error.localizedDescription)")
        }
    }

    #if os(iOS)
    private func normalizeAvatarImage(_ rawData: Data) -> (data: Data, mimeType: String)? {
        guard let image = UIImage(data: rawData) else { return nil }
        let maxDim: CGFloat = 512
        let size = image.size
        let scale = min(1.0, maxDim / max(size.width, size.height, 1))
        let targetSize = CGSize(
            width: max(1, round(size.width * scale)),
            height: max(1, round(size.height * scale))
        )
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let jpeg = rendered.jpegData(compressionQuality: 0.82) else { return nil }
        return (jpeg, "image/jpeg")
    }
    #endif

    public func uploadAvatar(rawImageData: Data) async {
        guard isAuthenticated, isServerOnline else {
            showToast("Server's offline — connect to update your photo", kind: .info)
            return
        }
        #if os(iOS)
        guard let prepared = normalizeAvatarImage(rawImageData) else {
            showToast("Couldn't read that image", kind: .error)
            return
        }
        #else
        let prepared = (data: rawImageData, mimeType: "image/jpeg")
        #endif

        isUpdatingAvatar = true
        defer { isUpdatingAvatar = false }

        do {
            let updatedUser = try await backendClient.uploadAvatar(
                baseUrl: serverConfig.backendUrl,
                token: serverConfig.bearerToken,
                mimeType: prepared.mimeType,
                imageData: prepared.data
            )
            saveCurrentUser(updatedUser)
            saveAvatarCache(prepared.data, version: updatedUser.avatarUpdatedAt, for: updatedUser.id)
            showToast("Profile picture updated")
        } catch BackendClientError.unauthorized {
            handleSessionExpired()
        } catch {
            showToast("Couldn't update photo: \(error.localizedDescription)", kind: .error)
        }
    }

    public func removeAvatar() async {
        guard isAuthenticated, isServerOnline else {
            showToast("Server's offline — connect to remove your photo", kind: .info)
            return
        }
        isUpdatingAvatar = true
        defer { isUpdatingAvatar = false }
        do {
            let updatedUser = try await backendClient.deleteAvatar(
                baseUrl: serverConfig.backendUrl,
                token: serverConfig.bearerToken
            )
            saveCurrentUser(updatedUser)
            saveAvatarCache(nil, version: nil, for: updatedUser.id)
            showToast("Profile picture removed")
        } catch BackendClientError.unauthorized {
            handleSessionExpired()
        } catch {
            showToast("Couldn't remove photo: \(error.localizedDescription)", kind: .error)
        }
    }

    /// Loads the persisted destination choice (`nil` = user/server default).
    private func loadDestination() {
        selectedDestinationId = UserDefaults.standard.string(forKey: userScopedKey(DefaultsKey.destination))
    }
    
    /// Persists the destination choice. Pass `nil` to use the server/user default.
    public func setDestination(_ id: String?) {
        selectedDestinationId = id
        let key = userScopedKey(DefaultsKey.destination)
        if let id {
            UserDefaults.standard.set(id, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
    
    /// Loads the persisted notification preference (enabled by default unless turned off).
    private func loadNotificationPreference() {
        if UserDefaults.standard.object(forKey: DefaultsKey.notifyOnCompletion) == nil {
            notifyOnCompletion = true
            UserDefaults.standard.set(true, forKey: DefaultsKey.notifyOnCompletion)
        } else {
            notifyOnCompletion = UserDefaults.standard.bool(forKey: DefaultsKey.notifyOnCompletion)
        }
    }

    private func loadNotificationJobHistory() {
        notifiedJobIds = Set(UserDefaults.standard.stringArray(forKey: userScopedKey(DefaultsKey.notifiedJobIds)) ?? [])
        trackedActiveJobIds = Set(UserDefaults.standard.stringArray(forKey: userScopedKey(DefaultsKey.trackedActiveJobIds)) ?? [])
    }

    private func saveNotifiedJobIds() {
        let bounded = Array(notifiedJobIds.suffix(500))
        if bounded.count != notifiedJobIds.count {
            notifiedJobIds = Set(bounded)
        }
        UserDefaults.standard.set(bounded, forKey: userScopedKey(DefaultsKey.notifiedJobIds))
    }

    private func saveTrackedActiveJobIds() {
        let bounded = Array(trackedActiveJobIds.suffix(500))
        if bounded.count != trackedActiveJobIds.count {
            trackedActiveJobIds = Set(bounded)
        }
        UserDefaults.standard.set(bounded, forKey: userScopedKey(DefaultsKey.trackedActiveJobIds))
    }

    private func trackSubmittedJob(id: String) {
        guard !id.isEmpty else { return }
        if trackedActiveJobIds.insert(id).inserted {
            saveTrackedActiveJobIds()
        }
    }

    /// Loads the persisted Dev Mode preference.
    private func loadDevMode() {
        devMode = UserDefaults.standard.bool(forKey: DefaultsKey.devMode)
    }

    /// Toggles Dev Mode (controls visibility of execution logs in job details).
    public func setDevMode(_ enabled: Bool) {
        devMode = enabled
        UserDefaults.standard.set(enabled, forKey: DefaultsKey.devMode)
    }

    private func loadDismissedJobIds() {
        let saved = UserDefaults.standard.stringArray(forKey: userScopedKey(DefaultsKey.dismissedJobIds)) ?? []
        dismissedJobIds = Set(saved)
    }

    private func saveDismissedJobIds() {
        // Keep bounded so UserDefaults never grows unboundedly over time.
        let bounded = Array(dismissedJobIds.suffix(500))
        if bounded.count != dismissedJobIds.count {
            dismissedJobIds = Set(bounded)
        }
        UserDefaults.standard.set(bounded, forKey: userScopedKey(DefaultsKey.dismissedJobIds))
    }

    /// Checks current iOS notification authorization status and optionally prompts once
    /// if the user hasn't chosen yet.
    public func syncNotificationAuthorization(requestIfNotDetermined: Bool) async {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            self.isNotificationSystemDenied = false
            if requestIfNotDetermined {
                let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
                self.isNotificationSystemDenied = !granted
            }
        case .denied:
            self.isNotificationSystemDenied = true
        case .authorized, .provisional, .ephemeral:
            self.isNotificationSystemDenied = false
        @unknown default:
            self.isNotificationSystemDenied = false
        }
        #endif
    }

    private func ensureNotificationAuthorizationIfNeeded() async {
        guard notifyOnCompletion else { return }
        await syncNotificationAuthorization(requestIfNotDetermined: true)
    }
    
    /// Toggles download completion notifications, requesting iOS permission if needed.
    public func setNotifyOnCompletion(_ enabled: Bool) {
        if enabled {
            #if canImport(UserNotifications)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let center = UNUserNotificationCenter.current()
                let settings = await center.notificationSettings()
                switch settings.authorizationStatus {
                case .denied:
                    self.isNotificationSystemDenied = true
                    self.notifyOnCompletion = false
                    UserDefaults.standard.set(false, forKey: DefaultsKey.notifyOnCompletion)
                    self.showToast("Notifications are disabled in iOS Settings", kind: .info)
                case .notDetermined:
                    let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
                    self.isNotificationSystemDenied = !granted
                    self.notifyOnCompletion = granted
                    UserDefaults.standard.set(granted, forKey: DefaultsKey.notifyOnCompletion)
                    if !granted {
                        self.showToast("Notifications aren't permitted in iOS Settings", kind: .info)
                    }
                default:
                    self.isNotificationSystemDenied = false
                    self.notifyOnCompletion = true
                    UserDefaults.standard.set(true, forKey: DefaultsKey.notifyOnCompletion)
                }
            }
            #else
            notifyOnCompletion = true
            UserDefaults.standard.set(true, forKey: DefaultsKey.notifyOnCompletion)
            #endif
        } else {
            notifyOnCompletion = false
            UserDefaults.standard.set(false, forKey: DefaultsKey.notifyOnCompletion)
        }
    }

    #if os(iOS)
    public func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundRefreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            print("[AppState] Could not schedule background refresh: \(error.localizedDescription)")
        }
    }

    private func startBackgroundPollLoop() {
        backgroundPollTask?.cancel()
        let holder = backgroundTaskHolder
        holder.begin(name: "MusicLabPollActiveDownloads") { [weak self] in
            Task { @MainActor [weak self] in
                self?.backgroundPollTask?.cancel()
                self?.backgroundPollTask = nil
            }
        }

        backgroundPollTask = Task { [weak self] in
            defer { holder.end() }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled, self.isAppInBackground else { return }
                if self.isServerOnline {
                    await self.refreshJobsFromBackend()
                } else if self.hasConfiguredServer {
                    await self.silentReconnectCheck()
                }
                if self.activeJobsCount == 0 && !self.isSubmitting && self.trackedActiveJobIds.isEmpty {
                    return
                }
            }
        }
    }

    private func endBackgroundPollTask() {
        backgroundPollTask?.cancel()
        backgroundPollTask = nil
        backgroundTaskHolder.end()
    }
    #endif

    public func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            isAppInBackground = false
            #if os(iOS)
            endBackgroundPollTask()
            #endif
            Task {
                await self.syncNotificationAuthorization(
                    requestIfNotDetermined: self.notifyOnCompletion && self.isAuthenticated
                )
                guard self.isAuthenticated else { return }
                if self.hasConfiguredServer && !self.isServerOnline && !self.isCheckingServer {
                    await self.silentReconnectCheck()
                } else if self.isServerOnline {
                    await self.refreshJobsFromBackend()
                }
            }
        case .background:
            isAppInBackground = true
            if isAuthenticated && notifyOnCompletion && (activeJobsCount > 0 || isSubmitting || !trackedActiveJobIds.isEmpty) {
                #if os(iOS)
                scheduleBackgroundRefresh()
                startBackgroundPollLoop()
                #endif
            }
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    public func performBackgroundRefreshCheck() async -> Bool {
        guard isAuthenticated, hasConfiguredServer else { return true }
        if !isServerOnline {
            await silentReconnectCheck()
        } else {
            await refreshJobsFromBackend()
        }
        #if os(iOS)
        if isAuthenticated && notifyOnCompletion && (activeJobsCount > 0 || !trackedActiveJobIds.isEmpty) {
            scheduleBackgroundRefresh()
        }
        #endif
        return isServerOnline
    }
    
    /// Fetches the server's destinations so Settings/imports can offer them.
    public func loadDestinations() async {
        guard isAuthenticated, isServerOnline, !serverConfig.bearerToken.isEmpty else { return }
        do {
            let response = try await backendClient.fetchDestinations(
                baseUrl: serverConfig.backendUrl,
                token: serverConfig.bearerToken
            )
            self.serverCanSelectDestination = response.canSelectDestination
            self.destinations = response.destinations
            if !self.canSelectDestination {
                if selectedDestinationId != nil {
                    setDestination(nil)
                }
            } else if let current = selectedDestinationId,
               !response.destinations.contains(where: { $0.id == current }) {
                setDestination(nil)
            }
        } catch BackendClientError.unauthorized {
            handleSessionExpired()
        } catch {
            print("[AppState] Error fetching destinations: \(error.localizedDescription)")
        }
    }
    
    private func startPolling() {
        Task { [weak self] in
            var offlineTick = 0
            while true {
                // Poll faster while downloads are active so progress/ETA feel live.
                let seconds = (self?.activeJobsCount ?? 0) > 0 ? 1 : 3
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                guard let self else { return }
                if self.isAppInBackground || !self.isAuthenticated { continue }
                if self.isServerOnline {
                    offlineTick = 0
                    await self.refreshJobsFromBackend()
                } else if !self.serverConfig.backendUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          !self.isCheckingServer {
                    // Retry silently every ~6 seconds so returning from offline / Tailscale reconnects automatically.
                    offlineTick += 1
                    if offlineTick >= 2 {
                        offlineTick = 0
                        await self.silentReconnectCheck()
                    }
                }
            }
        }
    }

    private func silentReconnectCheck() async {
        guard isAuthenticated, !serverConfig.backendUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            let health = try await backendClient.checkHealth(baseUrl: serverConfig.backendUrl)
            let me = try await backendClient.fetchCurrentUser(
                baseUrl: serverConfig.backendUrl,
                token: serverConfig.bearerToken
            )
            if let verifiedUser = me.user {
                saveCurrentUser(verifiedUser)
            }
            self.isServerOnline = true
            self.serverConfig.isConnected = true
            self.serverConfig.lastChecked = Date()
            self.consecutivePollFailures = 0
            let amdlStatus = health.services?.amdl?.available == true ? "amdl ready" : "amdl unavailable"
            self.serverStatusMessage = "Online (v\(health.version), \(amdlStatus))"
            await self.loadDestinations()
            await self.refreshJobsFromBackend()
            await self.syncUserAvatarIfNeeded()
        } catch BackendClientError.unauthorized {
            handleSessionExpired()
        } catch {
            // Stay silent during background reconnect attempts.
        }
    }

    public var activeJobsCount: Int {
        jobs.filter { $0.state.isActive }.count
    }

    public func displayMetadata(for job: Job) -> JobDisplayMetadata {
        let cached = resolvedJobMetadata[job.id]
        let title = nonEmptyTrimmed(cached?.title) ?? job.displayTitle
        let artistName = nonEmptyTrimmed(job.artistName)
            ?? nonEmptyTrimmed(cached?.artistName)
            ?? job.resolvedArtistName
        let albumName = nonEmptyTrimmed(cached?.albumName) ?? job.resolvedAlbumName
        let artworkUrl = nonEmptyTrimmed(job.artworkUrl) ?? nonEmptyTrimmed(cached?.artworkUrl)
        return JobDisplayMetadata(
            title: title,
            artistName: artistName,
            albumName: albumName,
            artworkUrl: artworkUrl
        )
    }

    public func resolveMetadataIfNeeded(for job: Job) async {
        let cached = resolvedJobMetadata[job.id]
        let hasArtwork = (nonEmptyTrimmed(job.artworkUrl) ?? nonEmptyTrimmed(cached?.artworkUrl)) != nil
        let hasCanonicalArtist = (nonEmptyTrimmed(job.artistName) ?? nonEmptyTrimmed(cached?.artistName)) != nil
        guard !(hasArtwork && hasCanonicalArtist) else { return }
        guard !resolvingJobMetadataIds.contains(job.id),
              !failedJobMetadataIds.contains(job.id) else {
            return
        }

        resolvingJobMetadataIds.insert(job.id)
        defer { resolvingJobMetadataIds.remove(job.id) }

        #if !os(Linux)
        if let item = try? await musicClient.fetchCatalogMetadata(forAppleMusicUrl: job.url) {
            cacheRawMetadata(
                title: item.title,
                artistName: item.artistName,
                albumName: item.albumName,
                artworkUrl: item.artworkUrl,
                forJobId: job.id
            )
            return
        }
        #endif

        failedJobMetadataIds.insert(job.id)
    }

    /// Returns the most recent job matching an Apple Music URL (by parsed
    /// resource type + ID, or by exact trimmed URL), ignoring dismissed jobs.
    public func job(forAppleMusicUrl url: String) -> Job? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let targetParsed = try? AppleMusicURL.parse(trimmed)

        return jobs.first { job in
            if let targetParsed, let jobParsed = try? AppleMusicURL.parse(job.url) {
                return targetParsed.effectiveResourceType == jobParsed.effectiveResourceType
                    && targetParsed.effectiveIdentifier == jobParsed.effectiveIdentifier
            }
            return job.url.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
        }
    }
    
    private var hasConfiguredServer: Bool {
        !serverConfig.backendUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !serverConfig.bearerToken.isEmpty
    }

    private func nonEmptyTrimmed(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func cacheRawMetadata(
        title: String?,
        artistName: String?,
        albumName: String? = nil,
        artworkUrl: String?,
        forJobId jobId: String
    ) {
        let existing = resolvedJobMetadata[jobId]
        guard let mergedTitle = nonEmptyTrimmed(title) ?? existing?.title else { return }
        resolvedJobMetadata[jobId] = JobDisplayMetadata(
            title: mergedTitle,
            artistName: nonEmptyTrimmed(artistName) ?? existing?.artistName,
            albumName: nonEmptyTrimmed(albumName) ?? existing?.albumName,
            artworkUrl: nonEmptyTrimmed(artworkUrl) ?? existing?.artworkUrl
        )
    }

    private func submitSingleJob(
        appleMusicUrl: String,
        name: String,
        title: String? = nil,
        artistName: String? = nil,
        albumName: String? = nil,
        artworkUrl: String? = nil,
        toastMessage: String
    ) async {
        if !isServerOnline {
            _ = await checkServerConnection()
        }
        guard isServerOnline else {
            showToast("Server's offline — connect in Settings to import", kind: .info)
            return
        }
        await ensureNotificationAuthorizationIfNeeded()
        do {
            let created = try await backendClient.submitJob(
                baseUrl: serverConfig.backendUrl,
                token: serverConfig.bearerToken,
                appleMusicUrl: appleMusicUrl,
                name: name,
                artistName: nonEmptyTrimmed(artistName),
                artworkUrl: nonEmptyTrimmed(artworkUrl),
                destinationId: effectiveSubmissionDestinationId
            )
            cacheRawMetadata(
                title: title,
                artistName: artistName,
                albumName: albumName,
                artworkUrl: artworkUrl,
                forJobId: created.id
            )
            trackSubmittedJob(id: created.id)
            await refreshJobsFromBackend()
            showToast(toastMessage)
        } catch BackendClientError.unauthorized {
            handleSessionExpired()
        } catch {
            showToast("Couldn't submit: \(error.localizedDescription)", kind: .error)
        }
    }

    public func submitImport(item: CatalogItem) {
        guard !isSubmitting else { return }
        guard hasConfiguredServer else {
            showToast("Server's offline — connect in Settings to import", kind: .info)
            return
        }
        isSubmitting = true
        Task {
            defer { self.isSubmitting = false }
            await self.submitSingleJob(
                appleMusicUrl: item.appleMusicUrl,
                name: "\(item.artistName) — \(item.title)",
                title: item.title,
                artistName: item.artistName,
                albumName: item.albumName,
                artworkUrl: item.artworkUrl,
                toastMessage: "Submitted '\(item.title)' to the server"
            )
        }
    }

    public func trackDownloadUrl(for track: TrackItem, in parent: CatalogItem) -> String {
        if let url = track.appleMusicUrl, !url.isEmpty {
            return url
        }
        let storefront = (try? AppleMusicURL.parse(parent.appleMusicUrl))?.storefront ?? "us"
        if parent.type == .album {
            return "https://music.apple.com/\(storefront)/album/\(parent.id)?i=\(track.id)"
        }
        return "https://music.apple.com/\(storefront)/song/\(track.id)"
    }

    public func submitTrackImport(track: TrackItem, in parent: CatalogItem) {
        guard !submittingTrackIds.contains(track.id) else { return }
        guard hasConfiguredServer else {
            showToast("Server's offline — connect in Settings to import", kind: .info)
            return
        }
        let url = trackDownloadUrl(for: track, in: parent)
        let resolvedArtist = nonEmptyTrimmed(track.artistName) ?? nonEmptyTrimmed(parent.artistName) ?? ""
        let resolvedArtwork = parent.type == .album ? parent.artworkUrl : nil
        let resolvedAlbum = parent.type == .album ? parent.title : nil
        submittingTrackIds.insert(track.id)
        Task {
            defer { self.submittingTrackIds.remove(track.id) }
            await self.submitSingleJob(
                appleMusicUrl: url,
                name: "\(resolvedArtist) — \(track.title)",
                title: track.title,
                artistName: resolvedArtist,
                albumName: resolvedAlbum,
                artworkUrl: resolvedArtwork,
                toastMessage: "Submitted '\(track.title)' to the server"
            )
        }
    }
    
    /// Queues multiple albums/items in batch (e.g. for downloading all of an artist's discography).
    public func submitBatchImports(items: [CatalogItem]) {
        guard !items.isEmpty else { return }
        guard isServerOnline, !serverConfig.bearerToken.isEmpty else {
            showToast("Server's offline — connect in Settings to import", kind: .info)
            return
        }
        Task {
            await self.ensureNotificationAuthorizationIfNeeded()
            var queuedCount = 0
            for item in items {
                do {
                    let created = try await backendClient.submitJob(
                        baseUrl: serverConfig.backendUrl,
                        token: serverConfig.bearerToken,
                        appleMusicUrl: item.appleMusicUrl,
                        name: "\(item.artistName) — \(item.title)",
                        artistName: self.nonEmptyTrimmed(item.artistName),
                        artworkUrl: self.nonEmptyTrimmed(item.artworkUrl),
                        destinationId: effectiveSubmissionDestinationId
                    )
                    self.cacheRawMetadata(
                        title: item.title,
                        artistName: item.artistName,
                        albumName: item.albumName,
                        artworkUrl: item.artworkUrl,
                        forJobId: created.id
                    )
                    self.trackSubmittedJob(id: created.id)
                    queuedCount += 1
                } catch {
                    print("[AppState] Failed to queue '\(item.title)': \(error.localizedDescription)")
                }
            }
            await self.refreshJobsFromBackend()
            self.showToast("Queued \(queuedCount) albums")
        }
    }
    
    public func submitUrlImport(url: String) {
        guard !isSubmitting else { return }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        
        do {
            let parsed = try AppleMusicURL.parse(trimmed)
            let typeName = parsed.effectiveResourceType.rawValue
            
            if parsed.effectiveResourceType == .artist {
                let rawName = parsed.slug?.replacingOccurrences(of: "-", with: " ").capitalized ?? "Artist \(parsed.effectiveIdentifier)"
                self.artistPromptItem = ArtistPromptData(id: parsed.effectiveIdentifier, name: rawName)
                return
            }
            
            let label = parsed.slug?.replacingOccurrences(of: "-", with: " ").capitalized ?? "Item \(parsed.effectiveIdentifier)"
            let itemName = "\(typeName.capitalized): \(label)"
            
            guard !serverConfig.backendUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !serverConfig.bearerToken.isEmpty else {
                showToast("Server's offline — connect in Settings to import this \(typeName)", kind: .info)
                return
            }
            
            isSubmitting = true
            Task {
                defer { self.isSubmitting = false }
                if !self.isServerOnline {
                    _ = await self.checkServerConnection()
                }
                guard self.isServerOnline else {
                    self.showToast("Server's offline — connect in Settings to import this \(typeName)", kind: .info)
                    return
                }
                await self.ensureNotificationAuthorizationIfNeeded()
                let resolvedCatalog = try? await self.musicClient.fetchCatalogMetadata(
                    forAppleMusicUrl: parsed.originalURL.absoluteString
                )
                let cleanArtist = self.nonEmptyTrimmed(resolvedCatalog?.artistName)
                let cleanTitle = self.nonEmptyTrimmed(resolvedCatalog?.title)
                let cleanArtwork = self.nonEmptyTrimmed(resolvedCatalog?.artworkUrl)
                let cleanAlbum = self.nonEmptyTrimmed(resolvedCatalog?.albumName)
                let submittedName: String
                if let cleanTitle {
                    submittedName = cleanArtist.map { "\($0) — \(cleanTitle)" } ?? cleanTitle
                } else {
                    submittedName = itemName
                }
                do {
                    let created = try await backendClient.submitJob(
                        baseUrl: serverConfig.backendUrl,
                        token: serverConfig.bearerToken,
                        appleMusicUrl: parsed.originalURL.absoluteString,
                        name: submittedName,
                        artistName: cleanArtist,
                        artworkUrl: cleanArtwork,
                        destinationId: effectiveSubmissionDestinationId
                    )
                    self.cacheRawMetadata(
                        title: cleanTitle,
                        artistName: cleanArtist,
                        albumName: cleanAlbum,
                        artworkUrl: cleanArtwork,
                        forJobId: created.id
                    )
                    self.trackSubmittedJob(id: created.id)
                    await self.refreshJobsFromBackend()
                    self.showToast("Submitted \(typeName) to the server")
                } catch {
                    self.showToast("Import failed: \(error.localizedDescription)", kind: .error)
                }
            }
        } catch let urlError as AppleMusicURLError {
            showToast("\(urlError.localizedDescription)", kind: .error)
        } catch {
            showToast("Invalid Apple Music URL: \(error.localizedDescription)", kind: .error)
        }
    }
    
    /// Handles incoming deep links (e.g. musiclab://import?url=...) from Shortcuts or the Share Sheet.
    public func handleIncomingURL(_ url: URL) {
        guard let deepLink = MusicLabDeepLink.parse(url) else {
            showToast("Unrecognized deep link", kind: .error)
            return
        }
        
        switch deepLink {
        case .importURL(let appleMusicUrl):
            guard isAuthenticated else {
                pendingImportURL = appleMusicUrl
                showToast("Sign in to download this link", kind: .info)
                return
            }
            Task { @MainActor in
                if !self.isServerOnline && !self.serverConfig.backendUrl.isEmpty && !self.serverConfig.bearerToken.isEmpty {
                    _ = await self.checkServerConnection()
                }
                if let parsed = try? AppleMusicURL.parse(appleMusicUrl), parsed.effectiveResourceType == .artist {
                    self.submitUrlImport(url: appleMusicUrl)
                } else {
                    self.selectedTab = .queue
                    self.submitUrlImport(url: appleMusicUrl)
                }
            }
        case .search(let term):
            // Queue the request even before login. `SearchView` consumes
            // it exactly once; after login completes we switch to Download.
            pendingSearchRequest = PendingSearchRequest(term: term)
            if isAuthenticated {
                selectedTab = .search
            }
        }
    }

    /// Navigate to the search tab or submit a queued import after sign-in/onboarding.
    public func executePendingSearchIfNeeded() {
        guard isAuthenticated else { return }
        if pendingSearchRequest != nil {
            selectedTab = .search
        }
        if let importUrl = pendingImportURL {
            pendingImportURL = nil
            if let parsed = try? AppleMusicURL.parse(importUrl), parsed.effectiveResourceType == .artist {
                submitUrlImport(url: importUrl)
            } else {
                selectedTab = .queue
                submitUrlImport(url: importUrl)
            }
        }
    }
    
    /// Immediate search (submit, filter change, explicit action).
    public func performSearch(query: String, filter: CatalogType? = nil) {
        startSearch(query: query, filter: filter, delaySeconds: 0)
    }

    /// Debounced search for keystroke-driven live results.
    public func performSearchDebounced(query: String, filter: CatalogType? = nil) {
        startSearch(query: query, filter: filter, delaySeconds: 0.3)
    }

    private func startSearch(query: String, filter: CatalogType?, delaySeconds: Double) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // Cancel any in-flight search; this one supersedes it.
        searchDebouncer.cancel()

        guard !trimmed.isEmpty else {
            searchResults = []
            searchErrorMessage = nil
            isSearching = false
            return
        }

        isSearching = true
        searchErrorMessage = nil

        searchDebouncer.schedule(delay: delaySeconds) { [self] in
            await self.runCatalogSearch(trimmed: trimmed, filter: filter)
        }
    }

    /// Runs the actual catalog search on the MainActor. `Task.isCancelled`
    /// reflects the debouncer's task, so a superseded search bails out before
    /// assigning results (preventing stale overwrites).
    private func runCatalogSearch(trimmed: String, filter: CatalogType?) async {
        #if !os(Linux)
        // If filtering by playlist, request Apple Music library access and merge library playlists
        let isPlaylistFilter = (filter == .playlist)
        if isPlaylistFilter {
            let authStatus = await authService.requestAccess()
            if Task.isCancelled { return }
            if authStatus != .authorized {
                searchErrorMessage = "Apple Music access denied. Enable it in Settings > Privacy & Security > Apple Music."
            }
        }

        do {
            let types: [AppleMusicResourceType]
            if let filter = filter {
                switch filter {
                case .song: types = [.song]
                case .album: types = [.album]
                case .playlist: types = [.playlist]
                case .artist: types = [.artist]
                }
            } else {
                types = [.album, .song, .playlist, .artist]
            }

            let catalogResults = try await musicClient.search(query: trimmed, types: types)
            if Task.isCancelled { return } // a newer search superseded this one

            var merged = catalogResults

            // Merge library playlists if authorized and playlist filter is active
            if isPlaylistFilter, authService.isAuthorized {
                let libraryPlaylists = await authService.searchLibraryPlaylists(term: trimmed)
                if Task.isCancelled { return }
                merged.append(contentsOf: libraryPlaylists)
            }

            searchResults = merged
            isSearching = false
        } catch is CancellationError {
            return // superseded; the newer search owns isSearching
        } catch {
            if Task.isCancelled { return }
            searchResults = []
            searchErrorMessage = "Live catalog lookup unavailable: \(error.localizedDescription)"
            isSearching = false
        }
        #else
        searchResults = []
        searchErrorMessage = "Apple Music catalog search isn't available in this build."
        isSearching = false
        #endif
    }
    
    public func cancelJob(id: String) {
        guard isServerOnline, !serverConfig.bearerToken.isEmpty else {
            showToast("Server's offline — can't cancel right now", kind: .info)
            return
        }
        Task {
            do {
                _ = try await backendClient.cancelJob(
                    baseUrl: serverConfig.backendUrl,
                    token: serverConfig.bearerToken,
                    jobId: id
                )
                await self.refreshJobsFromBackend()
                self.showToast("Job cancelled on the server")
            } catch {
                self.showToast("Couldn't cancel the job: \(error.localizedDescription)", kind: .error)
            }
        }
    }
    
    public func retryJob(id: String) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        guard isServerOnline, !serverConfig.bearerToken.isEmpty else {
            showToast("Server's offline — can't retry right now", kind: .info)
            return
        }
        let meta = displayMetadata(for: job)
        Task {
            await self.ensureNotificationAuthorizationIfNeeded()
            do {
                let created = try await backendClient.submitJob(
                    baseUrl: serverConfig.backendUrl,
                    token: serverConfig.bearerToken,
                    appleMusicUrl: job.url,
                    name: job.name,
                    artistName: meta.artistName,
                    artworkUrl: meta.artworkUrl,
                    destinationId: effectiveSubmissionDestinationId
                )
                self.cacheRawMetadata(
                    title: meta.title,
                    artistName: meta.artistName,
                    albumName: meta.albumName,
                    artworkUrl: meta.artworkUrl,
                    forJobId: created.id
                )
                self.trackSubmittedJob(id: created.id)
                await self.refreshJobsFromBackend()
                self.showToast("Retry queued as a new job")
            } catch {
                self.showToast("Retry failed: \(error.localizedDescription)", kind: .error)
            }
        }
    }
    
    public func clearCompletedJobs() {
        let toDismiss = jobs.filter { $0.state == .completed || $0.state == .cancelled }
        for j in toDismiss {
            dismissedJobIds.insert(j.id)
        }
        saveDismissedJobIds()
        jobs.removeAll { $0.state == .completed || $0.state == .cancelled }
        showToast("Cleared finished jobs")

        if isServerOnline, !serverConfig.bearerToken.isEmpty {
            Task {
                try? await backendClient.clearDoneJobs(
                    baseUrl: serverConfig.backendUrl,
                    token: serverConfig.bearerToken
                )
            }
        }
    }

    public func dismissJob(id: String) {
        dismissedJobIds.insert(id)
        saveDismissedJobIds()
        jobs.removeAll { $0.id == id }

        if isServerOnline, !serverConfig.bearerToken.isEmpty {
            Task {
                try? await backendClient.deleteJob(
                    baseUrl: serverConfig.backendUrl,
                    token: serverConfig.bearerToken,
                    jobId: id
                )
            }
        }
    }
    
    @discardableResult
    public func signIn(backendUrl: String, username: String, password: String) async -> Bool {
        let trimmedUrl = backendUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUrl.isEmpty else {
            authErrorMessage = "Enter your server URL."
            return false
        }
        guard !trimmedUser.isEmpty, !password.isEmpty else {
            authErrorMessage = "Enter both your username and password."
            return false
        }

        isSigningIn = true
        authErrorMessage = nil
        serverConfig.backendUrl = trimmedUrl
        authUsername = trimmedUser.lowercased()
        UserDefaults.standard.set(authUsername, forKey: DefaultsKey.lastUsername)
        persistConfig()

        defer { isSigningIn = false }

        do {
            let health = try await backendClient.checkHealth(baseUrl: trimmedUrl)
            let amdlStatus = health.services?.amdl?.available == true ? "amdl ready" : "amdl unavailable"
            self.isServerOnline = true
            self.serverConfig.isConnected = true
            self.serverConfig.lastChecked = Date()
            self.serverStatusMessage = "Online (v\(health.version), \(amdlStatus))"

            let login = try await backendClient.login(
                baseUrl: trimmedUrl,
                username: trimmedUser,
                password: password
            )

            self.serverConfig.bearerToken = login.token
            self.keychain.save(login.token)
            self.saveCurrentUser(login.user)

            // Reset any in-memory state from a prior account and load this user's stores.
            self.jobs = []
            self.previousJobStates = [:]
            self.destinations = []
            self.submittingTrackIds = []
            self.isSubmitting = false
            self.consecutivePollFailures = 0

            self.loadDestination()
            self.loadNotificationJobHistory()
            self.loadDismissedJobIds()
            self.loadCachedAvatarForCurrentUser()

            UserDefaults.standard.set(true, forKey: DefaultsKey.onboardingComplete)
            self.hasCompletedOnboarding = true
            self.selectedTab = .search
            self.persistConfig()

            await self.loadDestinations()
            await self.refreshJobsFromBackend()
            await self.syncUserAvatarIfNeeded()
            await self.syncNotificationAuthorization(requestIfNotDetermined: self.notifyOnCompletion)
            self.executePendingSearchIfNeeded()
            return true
        } catch BackendClientError.httpError(_, let message) {
            self.authErrorMessage = message
            return false
        } catch {
            self.isServerOnline = false
            self.serverConfig.isConnected = false
            self.authErrorMessage = error.localizedDescription
            return false
        }
    }

    public func signOut(reasonMessage: String? = nil) {
        let tokenToRevoke = serverConfig.bearerToken
        let baseUrl = serverConfig.backendUrl

        #if os(iOS)
        endBackgroundPollTask()
        #endif
        previewPlayer.stop()

        keychain.delete()
        serverConfig.bearerToken = ""
        clearCurrentUser()

        jobs = []
        previousJobStates = [:]
        resolvedJobMetadata = [:]
        resolvingJobMetadataIds = []
        failedJobMetadataIds = []
        destinations = []
        selectedDestinationId = nil
        dismissedJobIds = []
        notifiedJobIds = []
        trackedActiveJobIds = []
        submittingTrackIds = []
        isSubmitting = false
        authErrorMessage = reasonMessage
        persistConfig()

        if !tokenToRevoke.isEmpty && !baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Task {
                try? await backendClient.logout(baseUrl: baseUrl, token: tokenToRevoke)
            }
        }
    }

    private func handleSessionExpired() {
        guard isAuthenticated else { return }
        signOut(reasonMessage: "Session expired. Please sign in again.")
    }

    public func changePassword(currentPassword: String, newPassword: String) async throws {
        guard isAuthenticated else {
            throw BackendClientError.unauthorized
        }
        try await backendClient.changePassword(
            baseUrl: serverConfig.backendUrl,
            token: serverConfig.bearerToken,
            currentPassword: currentPassword,
            newPassword: newPassword
        )
        showToast("Password updated")
    }

    public func testServerConnection() {
        Task { await self.checkServerConnection() }
    }
    
    /// Checks backend health, verifies the active session, and refreshes destinations/jobs.
    @discardableResult
    public func checkServerConnection() async -> Bool {
        isCheckingServer = true
        serverStatusMessage = "Checking \(serverConfig.backendUrl)..."
        
        defer {
            isCheckingServer = false
            persistConfig()
        }
        
        do {
            let health = try await backendClient.checkHealth(baseUrl: serverConfig.backendUrl)
            self.isServerOnline = true
            self.serverConfig.isConnected = true
            self.serverConfig.lastChecked = Date()
            let amdlStatus = health.services?.amdl?.available == true ? "amdl ready" : "amdl unavailable"
            self.serverStatusMessage = "Online (v\(health.version), \(amdlStatus))"

            if isAuthenticated {
                let me = try await backendClient.fetchCurrentUser(
                    baseUrl: serverConfig.backendUrl,
                    token: serverConfig.bearerToken
                )
                if let verifiedUser = me.user {
                    saveCurrentUser(verifiedUser)
                }
                await self.loadDestinations()
                await self.refreshJobsFromBackend()
                await self.syncUserAvatarIfNeeded()
            }
            return true
        } catch BackendClientError.unauthorized {
            handleSessionExpired()
            return false
        } catch {
            self.isServerOnline = false
            self.serverConfig.isConnected = false
            self.serverStatusMessage = "Unreachable: \(error.localizedDescription)"
            return false
        }
    }
    
    /// Onboarding action: verify the entered configuration, and only advance
    /// past setup if the backend is actually reachable.
    public func testAndCompleteOnboarding() {
        Task {
            if await self.checkServerConnection() {
                self.completeOnboarding()
            }
        }
    }
    
    private static let isoFormatterWithFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoFormatterStandard: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private func parseISO8601Date(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        return Self.isoFormatterWithFractional.date(from: string)
            ?? Self.isoFormatterStandard.date(from: string)
    }

    private func sanitizeProgressHint(_ hint: String?) -> String? {
        guard var text = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        let replacements = [
            ("; awaiting Navidrome index cycle", ""),
            (" and verified in Navidrome", ""),
            (". Verifying in Navidrome...", "")
        ]
        for (target, replacement) in replacements {
            text = text.replacingOccurrences(of: target, with: replacement, options: .caseInsensitive)
        }
        if text.localizedCaseInsensitiveContains("Waiting for Navidrome") {
            return "Finalizing download..."
        }
        return text
    }

    public func refreshJobsFromBackend() async {
        guard isAuthenticated, isServerOnline, !serverConfig.bearerToken.isEmpty else { return }
        if jobs.isEmpty { isLoadingJobs = true }
        defer { isLoadingJobs = false }
        do {
            let summaries = try await backendClient.fetchJobs(
                baseUrl: serverConfig.backendUrl,
                token: serverConfig.bearerToken
            )
            
            // Map summaries to Job models
            let serverJobs = summaries.map { s in
                let cached = self.resolvedJobMetadata[s.id]
                return Job(
                    id: s.id,
                    type: s.type,
                    url: s.url,
                    name: s.name,
                    artistName: self.nonEmptyTrimmed(s.artistName) ?? self.nonEmptyTrimmed(cached?.artistName),
                    artworkUrl: self.nonEmptyTrimmed(s.artworkUrl) ?? self.nonEmptyTrimmed(cached?.artworkUrl),
                    state: JobState(rawValue: s.state) ?? .queued,
                    stage: s.stage.flatMap { JobStage(rawValue: $0) },
                    progressHint: sanitizeProgressHint(s.progressHint),
                    progressPercent: s.progressPercent,
                    progressCompleted: s.progressCompleted,
                    progressTotal: s.progressTotal,
                    etaSeconds: s.etaSeconds,
                    speedText: s.speedText,
                    createdAt: parseISO8601Date(s.createdAt) ?? Date(),
                    updatedAt: parseISO8601Date(s.updatedAt) ?? Date(),
                    startedAt: parseISO8601Date(s.startedAt),
                    finishedAt: parseISO8601Date(s.finishedAt),
                    exitCode: s.exitCode,
                    stdoutTail: s.stdoutTail,
                    stderrTail: s.stderrTail,
                    addedTracks: s.addedTracks?.map { JobAddedTrack(title: $0.title, artist: $0.artist, album: $0.album, path: $0.path) } ?? [],
                    navidrome: s.navidrome.map { JobNavidromeStatus(verified: $0.verified, matches: $0.matches) }
                )
            }
            self.jobs = serverJobs.filter { !self.dismissedJobIds.contains($0.id) }
            self.consecutivePollFailures = 0

            // Dispatch notifications whenever an observed/tracked download finishes
            // (succeeds or fails), and persist tracking across background/relaunches.
            var trackedChanged = false
            var notifiedChanged = false
            for job in serverJobs {
                if job.state.isActive {
                    if self.trackedActiveJobIds.insert(job.id).inserted {
                        trackedChanged = true
                    }
                } else {
                    let prevState = self.previousJobStates[job.id]
                    let wasActive = (prevState?.isActive == true) || self.trackedActiveJobIds.contains(job.id)
                    let shouldNotifyState = (job.state == .completed || job.state == .failed)

                    if self.notifyOnCompletion && wasActive && shouldNotifyState && !self.notifiedJobIds.contains(job.id) {
                        if self.notifiedJobIds.insert(job.id).inserted {
                            notifiedChanged = true
                        }
                        self.postCompletionNotification(for: job)
                    }

                    if self.trackedActiveJobIds.remove(job.id) != nil {
                        trackedChanged = true
                    }
                }
                self.previousJobStates[job.id] = job.state
            }
            if trackedChanged { self.saveTrackedActiveJobIds() }
            if notifiedChanged { self.saveNotifiedJobIds() }
        } catch BackendClientError.unauthorized {
            handleSessionExpired()
        } catch {
            consecutivePollFailures += 1
            if consecutivePollFailures >= 2 {
                isServerOnline = false
                serverConfig.isConnected = false
                serverStatusMessage = "Unreachable: \(error.localizedDescription)"
            }
            print("[AppState] Error fetching jobs: \(error.localizedDescription)")
        }
    }
    
    private func postCompletionNotification(for job: Job) {
        #if canImport(UserNotifications)
        let content = UNMutableNotificationContent()
        if job.state == .failed {
            content.title = "Download Failed"
            content.body = job.progressHint ?? "\(job.name) failed to download."
        } else {
            content.title = "Download Complete"
            if job.addedTracks.count > 0 {
                let countWord = job.addedTracks.count == 1 ? "track" : "tracks"
                content.body = "\(job.name) (\(job.addedTracks.count) \(countWord)) has finished downloading."
            } else {
                content.body = "\(job.name) has finished downloading."
            }
        }
        content.sound = .default
        content.userInfo = ["jobId": job.id]
        // Nil trigger delivers immediately (including foreground and background task endings).
        let request = UNNotificationRequest(identifier: "musiclab-job-\(job.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                print("[AppState] Error scheduling notification: \(error.localizedDescription)")
            }
        }
        #endif
    }
    
    /// Fetches a job's captured amdl output from `GET /logs?jobId=`.
    public func fetchJobLogs(jobId: String, limit: Int = 500) async -> [BackendLogEntry] {
        guard isAuthenticated, isServerOnline, !serverConfig.bearerToken.isEmpty else { return [] }
        do {
            let response = try await backendClient.fetchLogs(
                baseUrl: serverConfig.backendUrl,
                token: serverConfig.bearerToken,
                jobId: jobId,
                limit: limit
            )
            return response.logs
        } catch BackendClientError.unauthorized {
            handleSessionExpired()
            return []
        } catch {
            print("[AppState] Error fetching logs: \(error.localizedDescription)")
            return []
        }
    }
    
    public func showToast(_ message: String, kind: ToastKind = .success) {
        withAnimation {
            self.importFeedbackToast = message
            self.importFeedbackKind = kind
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation {
                if self.importFeedbackToast == message {
                    self.importFeedbackToast = nil
                }
            }
        }
    }
    
    private func loadSavedConfig() {
        if let data = UserDefaults.standard.data(forKey: DefaultsKey.serverConfig),
           let config = try? JSONDecoder().decode(ServerConfig.self, from: data) {
            var loaded = config
            if currentUser != nil, let token = keychain.load() {
                loaded.bearerToken = token
            } else {
                loaded.bearerToken = ""
            }
            self.serverConfig = loaded
        } else if currentUser != nil, let token = keychain.load() {
            self.serverConfig.bearerToken = token
        }
        hasCompletedOnboarding = isAuthenticated
    }
    
    /// Persists the current config: token to the keychain, the rest to
    /// UserDefaults (never the token). Safe to call repeatedly; no toast.
    private func persistConfig() {
        if !serverConfig.bearerToken.isEmpty {
            keychain.save(serverConfig.bearerToken)
        }
        var toSave = serverConfig
        toSave.bearerToken = ""
        if let data = try? JSONEncoder().encode(toSave) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.serverConfig)
        }
    }
    
    public func persistDraftConfig() {
        persistConfig()
    }

    public func saveConfig() {
        persistConfig()
        showToast("Settings saved")
    }
    
    /// Marks first-run setup complete and persists the entered config.
    public func completeOnboarding() {
        persistConfig()
        UserDefaults.standard.set(true, forKey: DefaultsKey.onboardingComplete)
        hasCompletedOnboarding = true
        Task { await self.syncNotificationAuthorization(requestIfNotDetermined: self.notifyOnCompletion) }
    }
    
    /// Defers setup: jumps to Settings so the user can configure manually.
    public func skipOnboarding() {
        UserDefaults.standard.set(true, forKey: DefaultsKey.onboardingComplete)
        hasCompletedOnboarding = true
        selectedTab = .settings
        Task { await self.syncNotificationAuthorization(requestIfNotDetermined: self.notifyOnCompletion) }
    }
}
