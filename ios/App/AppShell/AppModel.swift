import CaptureCore
import CaptureModels
import Foundation
import Observation
import VisitFlow

/// App-wide state: who is signed in, which server, the project cache, and the open visit.
@MainActor
@Observable
final class AppModel {
    let deps: AppDependencies
    let keeper: SessionKeeper
    let cache: ProjectCache
    let deviceID: String
    private(set) var signedIn: SignedInEngineer?
    /// Server chosen on the sign-in screen. `.demo` only exists in Debug builds.
    var serverChoice: ServerChoice
    /// The visit open on screen, if any.
    var openVisit: VisitViewModel?
    /// Bumped after anything that changes the visit list (sealed, uploaded, corrected).
    var visitsRevision = 0
    /// UX-S15: connection right now (offline line in the header, upload status).
    let network = NetworkStatus()
    /// Face ID lock (Settings).
    let lock = AppLockController()
    /// What the last "Download all" did ("All your projects are ready offline."); shown on the project list.
    var lastSyncMessage: String?
    /// C-02b: projects being downloaded or checked in the background right now (project number -> status).
    private(set) var syncStatus: [String: OfflineStatus] = [:]
    /// Bumped after a background check finished (the project list reads the cache again).
    private(set) var syncRevision = 0
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    /// "Download all" tapped while a background check was running: run it right after.
    @ObservationIgnored private var downloadAllWaiting = false
    /// Download projects in the background on Wi-Fi (Settings). On by default.
    var autoDownloadProjects: Bool {
        didSet { UserDefaults.standard.set(autoDownloadProjects, forKey: Self.autoDownloadKey) }
    }
    static let autoDownloadKey = "autoDownloadProjects"

    init(deps: AppDependencies) {
        self.deps = deps
        keeper = SessionKeeper(tokens: deps.tokens, records: deps.records, log: deps.log)
        cache = ProjectCache(root: deps.paths.projects)
        deviceID = AppDependencies.installID(at: deps.paths.deviceID)
        autoDownloadProjects = UserDefaults.standard.object(forKey: Self.autoDownloadKey) as? Bool ?? true
        // A sign-in for a server this build may not use (Release: plain http or the demo server) is dropped.
        keeper.enforceServerPolicy(isDebugBuild: AppDependencies.isDebugBuild)
        let record = keeper.signedIn
        if let r = record { cache.claim(forEngineer: r.engineer.engineerID) }
        signedIn = record
        serverChoice = record?.server ?? (AppDependencies.isDebugBuild && deps.liveServer == nil ? .demo
                                          : .live(baseURL: deps.defaultServerURL))
        deps.log.log(.appLaunched, ["app_version": AppDependencies.appVersion])
        network.start()
        network.onChange = { [weak self] in self?.syncProjects() }
        for s in standins where StandIn(rawValue: s.name) != nil {
            deps.log.log(.appStandinActive, ["standin": s.name])
        }
    }

    /// The server for the current choice. Release builds can never pick the demo server.
    var api: ServerAPI {
        if AppDependencies.isDebugBuild, serverChoice == .demo {
            return DemoServerAPI(fileDirectory: deps.paths.demoFiles)
        }
        if case .live(let url) = serverChoice, let make = deps.liveServer { return make(url) }
        if let make = deps.liveServer { return make(deps.defaultServerURL) }  // Release: never the demo server
        return DemoServerAPI(fileDirectory: deps.paths.demoFiles)
    }

    var isDemoServer: Bool { serverChoice == .demo || deps.liveServer == nil }

    var standins: [StandInRow] {
        SettingsInfo.activeStandins(server: isDemoServer ? .demo : serverChoice,
                                    serverReported: signedIn?.serverStandins ?? [])
    }

    func signInModel() -> SignInModel {
        SignInModel(api: api, server: serverChoice, keeper: keeper, deviceID: deviceID, log: deps.log)
    }

    func refreshSignedIn() {
        signedIn = keeper.signedIn
        // Downloaded projects belong to the engineer who downloaded them (security review AS-6).
        if let r = signedIn { cache.claim(forEngineer: r.engineer.engineerID) }
        syncProjects()
    }

    /// C-02b: check every project in the background. On Wi-Fi (and with the setting on) it downloads projects that
    /// aren't on the device and updates changed drawings; on mobile data it only marks "Update available". Called when
    /// the app opens or comes back, after sign-in, when the connection changes and when the list is refreshed. Never
    /// while a visit is open (it would compete with photos and scans), and one run at a time.
    /// `all`: the engineer tapped "Download all" (downloads even on mobile data, after asking, and reports back).
    func syncProjects(all: Bool = false) {
        // Not in screenshot mode: UI tests and the screenshot tour need the same screens every run.
        if all, syncTask != nil { downloadAllWaiting = true; return }
        guard !AppDependencies.screenshotMode || all, signedIn != nil, openVisit == nil, syncTask == nil else { return }
        guard network.isOnline else {
            if all { lastSyncMessage = "No connection. Try again when you're online." }
            return
        }
        let allowed = all || (autoDownloadProjects && network.isUnmetered)
        let hasDevice = deps.storage != nil
        let sync = ProjectAutoSync(api: api, cache: cache, downloader: downloader(), log: deps.log,
                                   freeBytes: { hasDevice ? try? DeviceFreeSpace().availableBytes() : nil })
        syncTask = Task { [weak self] in
            let report = await sync.run(downloadsAllowed: allowed) { n, s in
                Task { @MainActor in self?.syncStatus[n] = s }
            }
            await MainActor.run {
                guard let self else { return }
                if all { self.lastSyncMessage = report?.message ?? "Couldn't reach Design Hub. Try again later." }
                self.syncStatus = [:]
                self.syncTask = nil
                self.syncRevision += 1
                if self.downloadAllWaiting { self.downloadAllWaiting = false; self.syncProjects(all: true) }
            }
        }
    }

    /// True while a background download of this project is running (its screen waits instead of starting another).
    func isSyncing(_ projectNumber: String) -> Bool {
        if case .downloading = syncStatus[projectNumber] { return true }
        return false
    }

    func signOut() {
        try? keeper.signOut()
        openVisit = nil
        // A build made for a real test server goes back to it (also after trying the demo server).
        if let url = AppDependencies.builtInDevServerURL, !AppDependencies.screenshotMode { serverChoice = .live(baseURL: url) }
        refreshSignedIn()
    }

    var starter: VisitStarter {
        VisitStarter(cache: cache, checklists: deps.checklists, device: deps.device,
                     standins: standins.map(\.name).filter { StandIn(rawValue: $0) != nil }, log: deps.log)
    }

    func downloader() -> ProjectDownloader {
        ProjectDownloader(api: api, cache: cache, fetcher: isDemoServer ? LocalFileFetcher() : deps.fetcher,
                          log: deps.log)
    }

    /// Less than 3 GB free: what to tell the engineer before a visit starts (they may still start). nil = fine.
    func storageWarningBeforeVisit() -> String? {
        guard let s = deps.storage else { return nil }
        return StorageAdvice.startVisitWarning(s.startVisitCheck())
    }

    /// Start a visit. Works offline.
    func startVisit(origin: VisitOrigin, jobType: JobType, projectAddress: String?, mode: VisitMode) throws {
        let w = try starter.start(origin: origin, jobType: jobType, signedIn: signedIn, repository: deps.repository,
                                  projectAddress: projectAddress, mode: mode)
        open(w)
    }

    func resumeVisit(id: String) throws { open(try deps.repository.open(visitID: id)) }

    func startCorrection(of visitID: String) throws {
        let old = try deps.repository.open(visitID: visitID).draft
        open(try Correction.start(from: old, using: deps.corrections, log: deps.log))
    }

    private func open(_ w: VisitWriter) {
        deps.log.log(.visitResumed, ["visit_id": w.draft.visitID])
        openVisit = VisitViewModel(writer: w, app: self)
    }

    func closeVisit() {
        openVisit = nil
        visitsRevision += 1
        syncProjects()
    }

    /// UX-S15: try every waiting upload now.
    func uploadNow() {
        deps.uploads.uploadNow()
        visitsRevision += 1
    }
}
