import AppKit
import CoreGraphics
import Foundation
import PasswordManagerCore
import SwiftUI

public enum SidebarSelection: Hashable {
    case all
    case favorites
    case category(ItemCategory)
    case tag(String)
    case watchtower
    case archive
    case trash
    case folder(UUID?)
}

public enum SettingsKey {
    public static let autoLockMinutes = "autoLockMinutes"
    public static let lockOnSleep = "lockOnSleep"
    public static let clipboardSeconds = "clipboardSeconds"
    public static let touchID = "touchIDEnabled"
    public static let quickUnlockHours = "quickUnlockHours"
    public static let cliIntegration = "cliIntegrationEnabled"
    public static let sshAgent = "sshAgentEnabled"
    public static let itemSort = "itemSort"
    public static let siteIcons = "siteIconsEnabled"
    public static let copyCodeAfterFill = "copyCodeAfterFill"
    public static let appleWatch = "appleWatchUnlock"

    static let defaults: [String: Any] = [
        autoLockMinutes: 10,
        lockOnSleep: true,
        clipboardSeconds: 90,
        touchID: true,
        quickUnlockHours: 12,
        cliIntegration: false,
        sshAgent: false,
        itemSort: ItemSort.title.rawValue,
        siteIcons: true,
        copyCodeAfterFill: true,
        appleWatch: false,
    ]
}

enum AppError: Error, LocalizedError {
    case secretKeyNeeded
    case secretKeyMalformed
    case passwordsDiffer
    case manyOneTimeCodes(Int)

    var errorDescription: String? {
        switch self {
        case .secretKeyNeeded: return "この Mac には Secret Key が保存されていない。緊急キットの Secret Key を入れる"
        case .secretKeyMalformed: return "Secret Key の形が違う（P1- で始まる）"
        case .passwordsDiffer: return "2回の入力が一致しない"
        case .manyOneTimeCodes(let count): return "QR コードが\(count)個あり、どれがこの項目のものか分からない。1つだけ見える状態にする"
        }
    }
}

public struct AgentGrant: Equatable, Sendable {
    public var session: TerminalSession
    public var grantedAt: Date
    public var lastUsed: Date
    public var items: Set<UUID>? = nil
}

@MainActor
public final class AppModel: ObservableObject {
    public static let agentIdleLimit: TimeInterval = 10 * 60
    public static let agentMaxAge: TimeInterval = 12 * 3600

    public enum Phase: Equatable {
        case setup
        case locked
        case unlocked
    }

    @Published public private(set) var phase: Phase {
        didSet { syncEnvMounts() }
    }
    @Published public private(set) var contents = VaultContents() {
        didSet { syncEnvMounts() }
    }
    @Published public var sidebar: SidebarSelection? = .all
    @Published public var selectedItemID: UUID?
    @Published public var searchText = ""
    @Published public var errorMessage: String?
    @Published public private(set) var isWorking = false
    @Published public var emergencyKit: SecretKey?
    @Published public var largeType: LargeTypeRequest?
    @Published public var syncMessage: String?
    @Published public private(set) var needsSecretKey = false
    @Published public private(set) var quickUnlockAvailable = false
    @Published public private(set) var compromisedPasswords: Set<String> = []
    @Published public private(set) var breachCheck: BreachCheckState = .notRun
    @Published public private(set) var twoFactorDirectory: TwoFactorDirectory?
    @Published public private(set) var twoFactorCheck: BreachCheckState = .notRun
    @Published public private(set) var breachedSites: BreachedSites?
    @Published public private(set) var siteBreachCheck: BreachCheckState = .notRun
    @Published public private(set) var agentGrants: [String: AgentGrant] = [:]
    @Published public private(set) var agentActivity = AgentActivityLog()
    @Published public private(set) var agentProblem: String?
    @Published public private(set) var sshAgentProblem: String?
    @Published public private(set) var olderVaultMessage: String?
    @Published public private(set) var snapshots: [VaultSnapshot] = []
    @Published public private(set) var siteIcons: [String: Data] = [:]
    @Published public private(set) var isRefreshingSiteIcons = false
    @Published public private(set) var usage = UsageLog()
    @Published public var itemSort: ItemSort = .title {
        didSet { defaults.set(itemSort.rawValue, forKey: SettingsKey.itemSort) }
    }

    public enum BreachCheckState: Equatable {
        case notRun
        case running(done: Int, total: Int)
        case finished(Date)
        case failed(String)
    }

    private(set) var store: VaultStore {
        willSet { objectWillChange.send() }
    }
    let secretKeys: SecretKeyStore
    let defaults: UserDefaults
    let iterations: Int
    let minimumIterations: Int
    let biometrics: BiometricAuthenticator
    let clipboard: ClipboardManager
    let terminalSession: @Sendable (AgentPeer) -> TerminalSession
    let now: () -> Date
    let fetchTwoFactorList: @Sendable () async throws -> Data
    let scanQRCodes: @Sendable () async throws -> [String]
    let fetchBreachList: @Sendable () async throws -> Data
    let fetchSiteIcon: @Sendable (String) async -> Data?
    let askSecret: @MainActor (SecretAsk) async -> String?

    private var session: VaultSession?
    private(set) var secretKey: SecretKey?
    private var quickUnlockKey: Data?
    private var quickUnlockExpiry: Date?
    private var observers: [NSObjectProtocol] = []
    private var idleTimer: Timer?
    private var agentServer: AgentServer?
    private var sshAgentServer: SSHAgentServer?
    private var pendingAgentApprovals: [String: Task<Bool, Never>] = [:]
    private var pendingOlder: (session: VaultSession, key: SecretKey)?

    public init(
        store: VaultStore = VaultStore.standard(revisions: RevisionStores.platformDefault()),
        secretKeys: SecretKeyStore = SecretKeyStores.platformDefault(),
        defaults: UserDefaults = .standard,
        iterations: Int = KDFParameters.defaultIterations,
        minimumIterations: Int = KDFParameters.minimumIterations,
        biometrics: BiometricAuthenticator = SystemBiometrics(),
        clipboard: ClipboardManager = ClipboardManager(),
        terminalSession: @escaping @Sendable (AgentPeer) -> TerminalSession = TerminalSession.of,
        now: @escaping () -> Date = Date.init,
        fetchTwoFactorList: @escaping @Sendable () async throws -> Data = AppModel.downloadTwoFactorList,
        scanQRCodes: @escaping @Sendable () async throws -> [String] = QRCodeReader.scanScreens,
        fetchBreachList: @escaping @Sendable () async throws -> Data = AppModel.downloadBreachList,
        fetchSiteIcon: @escaping @Sendable (String) async -> Data? = AppModel.downloadSiteIcon,
        askSecret: @escaping @MainActor (SecretAsk) async -> String? = SecretPrompt.ask
    ) {
        defaults.register(defaults: SettingsKey.defaults)
        self.store = store
        self.secretKeys = secretKeys
        self.defaults = defaults
        self.iterations = iterations
        self.minimumIterations = minimumIterations
        self.biometrics = biometrics
        self.clipboard = clipboard
        self.terminalSession = terminalSession
        self.now = now
        self.fetchTwoFactorList = fetchTwoFactorList
        self.scanQRCodes = scanQRCodes
        self.fetchBreachList = fetchBreachList
        self.fetchSiteIcon = fetchSiteIcon
        self.askSecret = askSecret
        self.itemSort = ItemSort(rawValue: defaults.string(forKey: SettingsKey.itemSort) ?? "") ?? .title
        self.phase = store.exists ? .locked : .setup
        refreshLockState()
    }

    public var vaultPath: String { store.url.path }
    public var canRelocateVault: Bool { store.canRelocate }
    public var vaultIsAtDefaultLocation: Bool { store.isAtDefaultLocation }

    public func moveVault(to directory: URL) {
        guard let session else { return }
        do {
            let moved = try store.relocated(to: directory)
            let reopened = try VaultSession.unlock(store: moved, vaultKeyData: session.vaultKeyData)
            store = moved
            self.session = reopened
            contents = reopened.contents
            syncMessage = "保管庫を \(moved.url.path) に移しました。別の Mac では「保管庫のファイルを開く…」でこのファイルを選んでください。"
            refreshSnapshots()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func useVault(at url: URL) {
        guard phase == .setup || phase == .locked else { return }
        do {
            _ = try VaultLocation.check(url)
            store = try store.pointing(to: url)
            forgetQuickUnlock()
            errorMessage = nil
            phase = .locked
            refreshLockState()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public var autoLockMinutes: Int { defaults.integer(forKey: SettingsKey.autoLockMinutes) }
    public var clipboardSeconds: Int { defaults.integer(forKey: SettingsKey.clipboardSeconds) }
    public var touchIDEnabled: Bool { defaults.bool(forKey: SettingsKey.touchID) }
    public var biometricsAvailable: Bool { biometrics.isAvailable }
    public var cliIntegrationEnabled: Bool { defaults.bool(forKey: SettingsKey.cliIntegration) }
    public var agentRunning: Bool { agentServer?.isRunning ?? false }
    public var sshAgentEnabled: Bool { defaults.bool(forKey: SettingsKey.sshAgent) }
    public var sshAgentRunning: Bool { sshAgentServer?.isRunning ?? false }
    public var sshAgentPath: String { SSHAgentSocket.defaultPath(for: store) }

    func refreshLockState() {
        guard phase != .setup else { return }
        if let expiry = quickUnlockExpiry, expiry <= Date() {
            forgetQuickUnlock()
        }
        quickUnlockAvailable = quickUnlockKey != nil && touchIDEnabled && biometrics.isAvailable
        if phase == .locked, let file = try? store.read() {
            needsSecretKey = (try? secretKeys.load(vaultID: file.vaultID)) == nil
        }
    }

    public func createVault(password: String, confirmation: String) async {
        guard password == confirmation else {
            errorMessage = AppError.passwordsDiffer.localizedDescription
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try MasterPassword.validateNew(password)
            let key = SecretKey.generate()
            let store = self.store
            let iterations = self.iterations
            let session = try await Task.detached(priority: .userInitiated) {
                try VaultSession.create(store: store, password: password, secretKey: key, iterations: iterations)
            }.value
            do {
                try secretKeys.save(key, vaultID: session.vaultID)
            } catch {
                errorMessage = "Secret Key をキーチェーンに保存できなかった。緊急キットを必ず控える（\(error.localizedDescription)）"
            }
            emergencyKit = key
            finishUnlock(session, key: key)
            updateAgentServer()
            updateSSHAgentServer()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func unlock(password: String, secretKeyText: String = "") async {
        isWorking = true
        defer { isWorking = false }
        let store = self.store
        let secretKeys = self.secretKeys
        let minimumIterations = self.minimumIterations
        do {
            let (session, key, typed, seen) = try await Task.detached(priority: .userInitiated) { () throws -> (VaultSession, SecretKey, Bool, Int?) in
                let file = try store.read()
                let seen = store.revisions?.lastSeen(vaultID: file.vaultID)
                var typed = false
                let key: SecretKey
                if let stored = try? secretKeys.load(vaultID: file.vaultID) {
                    key = stored
                } else {
                    let text = secretKeyText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { throw AppError.secretKeyNeeded }
                    guard let parsed = try? SecretKey(parsing: text) else { throw AppError.secretKeyMalformed }
                    key = parsed
                    typed = true
                }
                let session = try VaultSession.unlock(
                    store: store, password: password, secretKey: key, minimumIterations: minimumIterations, allowOlder: true
                )
                return (session, key, typed, seen)
            }.value
            if typed {
                try? secretKeys.save(key, vaultID: session.vaultID)
            }
            if let seen, session.contents.revision < seen {
                pendingOlder = (session, key)
                olderVaultMessage = VaultError.olderThanSeen(seen: seen, found: session.contents.revision).localizedDescription
                return
            }
            finishUnlock(session, key: key)
        } catch {
            errorMessage = error.localizedDescription
            refreshLockState()
        }
    }

    public func unlockWithBiometrics() async {
        refreshLockState()
        guard quickUnlockAvailable, let key = quickUnlockKey, let secretKey else { return }
        do {
            try await biometrics.authenticate(reason: "保管庫のロックを解除する")
            let session = try VaultSession.unlock(store: store, vaultKeyData: key)
            finishUnlock(session, key: secretKey)
        } catch let error as VaultError {
            forgetQuickUnlock()
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = nil
        }
    }

    public func acceptOlderVault() {
        guard let pending = pendingOlder else { return }
        pendingOlder = nil
        olderVaultMessage = nil
        do {
            try pending.session.adoptCurrentFile()
            finishUnlock(pending.session, key: pending.key)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func rejectOlderVault() {
        pendingOlder = nil
        olderVaultMessage = nil
        errorMessage = "古い保管庫は開かなかった。設定のバックアップから戻すか、保管庫のファイルを確かめる"
    }

    public func refreshSnapshots() {
        snapshots = store.snapshots()
    }

    public func makeSnapshot() {
        do {
            try store.makeSnapshot(at: now())
        } catch {
            errorMessage = error.localizedDescription
        }
        refreshSnapshots()
    }

    public func restore(_ snapshot: VaultSnapshot) {
        guard let session else { return }
        do {
            try session.restore(snapshot)
            contents = session.contents
            selectedItemID = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        refreshSnapshots()
    }

    func finishUnlock(_ session: VaultSession, key: SecretKey) {
        self.session = session
        self.secretKey = key
        contents = session.contents
        let date = now()
        if !contents.expiredTrash(at: date).isEmpty {
            mutate { $0.purgeTrash(at: date) }
        }
        errorMessage = nil
        mergeConflictCopies()
        needsSecretKey = false
        if twoFactorDirectory == nil { loadCachedTwoFactor() }
        if breachedSites == nil { loadCachedBreaches() }
        usage = UsageLog.load(from: usageURL, vaultID: session.vaultID)
        usage.keepOnly(Set(contents.items.map(\.id)))
        loadCachedSiteIcons()
        if touchIDEnabled && biometrics.isAvailable {
            quickUnlockKey = session.vaultKeyData
            let hours = max(1, defaults.integer(forKey: SettingsKey.quickUnlockHours))
            quickUnlockExpiry = Date().addingTimeInterval(TimeInterval(hours * 3600))
        }
        phase = .unlocked
    }

    public var siteIconsEnabled: Bool {
        get { defaults.bool(forKey: SettingsKey.siteIcons) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: SettingsKey.siteIcons)
            if newValue {
                loadCachedSiteIcons()
            } else {
                siteIcons = [:]
                try? FileManager.default.removeItem(at: siteIconDirectory)
            }
        }
    }

    public var siteIconDirectory: URL {
        store.supportDirectory.appendingPathComponent("icons", isDirectory: true)
    }

    var siteIconCache: SiteIconCache? {
        guard let session else { return nil }
        return SiteIconCache(directory: siteIconDirectory, vaultKeyData: session.vaultKeyData)
    }

    var siteIconHosts: [String] {
        Array(Set(contents.items.compactMap(SiteIcons.host(for:)))).sorted()
    }

    public func siteIcon(for item: Item) -> Data? {
        SiteIcons.host(for: item).flatMap { siteIcons[$0] }
    }

    func loadCachedSiteIcons() {
        guard siteIconsEnabled, let cache = siteIconCache else { return }
        var found: [String: Data] = [:]
        for host in siteIconHosts {
            if let data = cache.image(for: host) { found[host] = data }
        }
        siteIcons = found
    }

    public func refreshSiteIcons() async {
        guard siteIconsEnabled, phase == .unlocked, !isRefreshingSiteIcons, let cache = siteIconCache else { return }
        let date = now()
        let hosts = siteIconHosts.filter { cache.needsDownload($0, now: date) }
        guard !hosts.isEmpty else { return }
        isRefreshingSiteIcons = true
        defer { isRefreshingSiteIcons = false }
        let fetch = fetchSiteIcon
        var index = 0
        while index < hosts.count {
            let batch = Array(hosts[index..<min(index + 4, hosts.count)])
            index += batch.count
            let results = await withTaskGroup(of: (String, Data?).self) { group in
                for host in batch {
                    group.addTask { (host, await fetch(host)) }
                }
                var collected: [(String, Data?)] = []
                for await result in group { collected.append(result) }
                return collected
            }
            guard phase == .unlocked, siteIconsEnabled, let current = siteIconCache else { return }
            for (host, data) in results {
                let image = data.flatMap { SiteIcons.isImage($0) ? $0 : nil }
                try? current.store(image, for: host, at: date)
                if let image { siteIcons[host] = image }
            }
        }
    }

    nonisolated public static func downloadSiteIcon(host: String) async -> Data? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        for url in SiteIcons.candidates(for: host) {
            var request = URLRequest(url: url)
            request.setValue("password-manager", forHTTPHeaderField: "User-Agent")
            guard let result = try? await session.data(for: request),
                  let http = result.1 as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.scheme == "https",
                  SiteIcons.isImage(result.0)
            else { continue }
            return result.0
        }
        return nil
    }

    public var usageURL: URL {
        store.supportDirectory.appendingPathComponent("usage.json")
    }

    public func markUsed(_ id: UUID, app bundleID: String? = nil) {
        guard let session else { return }
        if usage.vaultID != session.vaultID { usage = UsageLog(vaultID: session.vaultID) }
        if let bundleID {
            usage.recordApp(bundleID, item: id, at: now())
        } else {
            usage.record(id, at: now())
        }
        saveUsage()
    }

    func saveUsage() {
        if let data = try? usage.encoded() { try? AppModel.writePrivate(data, to: usageURL) }
    }

    public func copy(_ value: String, from id: UUID) {
        copy(value)
        markUsed(id)
    }

    public func lock() {
        guard phase == .unlocked else { return }
        session = nil
        contents = VaultContents()
        usage = UsageLog()
        siteIcons = [:]
        selectedItemID = nil
        searchText = ""
        compromisedPasswords = []
        breachCheck = .notRun
        emergencyKit = nil
        largeType = nil
        agentGrants = [:]
        agentActivity = AgentActivityLog()
        phase = .locked
        if !touchIDEnabled { forgetQuickUnlock() }
        refreshLockState()
    }

    public func forgetQuickUnlock() {
        quickUnlockKey = nil
        quickUnlockExpiry = nil
        quickUnlockAvailable = false
    }

    public func mergeConflictCopies() {
        guard let session, !store.conflictCopies().isEmpty else { return }
        do {
            let report = try session.mergeConflictCopies(at: now())
            contents = session.contents
            if !report.copies.isEmpty { syncMessage = report.text }
        } catch {
            errorMessage = "競合した版をまとめられなかった（\(error.localizedDescription)）"
        }
    }

    public func reloadFromDisk() {
        guard let session else { return }
        do {
            try session.reload()
            contents = session.contents
            mergeConflictCopies()
        } catch {
            lock()
            errorMessage = error.localizedDescription
        }
    }

    func mutate(_ body: (inout VaultContents) throws -> Void) {
        guard let session else { return }
        do {
            try session.modify(body)
            contents = session.contents
        } catch {
            errorMessage = error.localizedDescription
            contents = session.contents
        }
    }

    public func save(_ item: Item) {
        mutate { contents in
            if contents.item(id: item.id) == nil {
                contents.add(item)
            }
            try contents.update(item)
        }
        selectedItemID = item.id
    }

    public func restoreValue(_ entry: FieldHistoryEntry, of id: UUID) {
        mutate { contents in
            guard let item = contents.item(id: id), item.isActive else { return }
            try contents.update(item.restoring(entry))
        }
    }

    public func restoreVersion(_ version: ItemVersion, of id: UUID) {
        mutate { contents in
            guard let item = contents.item(id: id), item.isActive else { return }
            try contents.update(item.restoring(version))
        }
    }

    public func duplicate(_ id: UUID) {
        var copy: Item?
        mutate { copy = try $0.duplicate(id, at: now()) }
        guard let copy else { return }
        if !visibleItems.contains(where: { $0.id == copy.id }) { sidebar = .all }
        selectedItemID = copy.id
    }

    public func showLargeType(_ label: String, _ value: String) {
        guard phase == .unlocked, !value.isEmpty else { return }
        largeType = LargeTypeRequest(label: label, value: value)
    }

    public func link(_ first: UUID, _ second: UUID) {
        mutate { try $0.link(first, second, at: now()) }
    }

    public func unlink(_ first: UUID, _ second: UUID) {
        mutate { try $0.unlink(first, second, at: now()) }
    }

    public func open(_ id: UUID) {
        guard let item = contents.item(id: id) else { return }
        if !visibleItems.contains(where: { $0.id == id }) {
            searchText = ""
            sidebar = item.isDeleted ? .trash : item.isArchived ? .archive : .all
        }
        selectedItemID = id
    }

    public func toggleFavorite(_ id: UUID) {
        mutate { contents in
            guard var item = contents.item(id: id) else { return }
            item.favorite.toggle()
            try contents.update(item)
        }
    }

    public func setWatchtowerIgnored(_ id: UUID, _ kind: WatchtowerIssue, _ ignored: Bool) {
        mutate { contents in
            guard var item = contents.item(id: id) else { return }
            item.watchtowerIgnored.removeAll { $0 == kind }
            if ignored { item.watchtowerIgnored.append(kind) }
            try contents.update(item)
        }
    }

    public func clearWatchtowerIgnores(_ id: UUID) {
        mutate { contents in
            guard var item = contents.item(id: id), !item.watchtowerIgnored.isEmpty else { return }
            item.watchtowerIgnored = []
            try contents.update(item)
        }
    }

    public func setArchived(_ id: UUID, _ archived: Bool) {
        mutate { try $0.setArchived(id, archived) }
        if selectedItemID == id { selectedItemID = nil }
    }

    public func deletePermanently(_ id: UUID) {
        mutate { try $0.deletePermanently(id, at: now()) }
        if selectedItemID == id { selectedItemID = nil }
    }

    public func moveToTrash(_ id: UUID) {
        let date = now()
        mutate { try $0.moveToTrash(id, at: date) }
        if selectedItemID == id { selectedItemID = nil }
    }

    public func restoreFromTrash(_ id: UUID) {
        let date = now()
        mutate { try $0.restoreFromTrash(id, at: date) }
        if selectedItemID == id { selectedItemID = nil }
    }

    public var selectedFolderID: UUID? {
        if case .folder(let id)? = sidebar { return contents.normalizedFolderID(id) }
        return nil
    }

    @discardableResult
    public func createFolder(named name: String, autofill: Bool = true) -> Bool {
        let date = now()
        var created: Folder?
        mutate { created = try $0.createFolder(named: name, autofill: autofill, at: date) }
        guard let created else { return false }
        sidebar = .folder(created.id)
        return true
    }

    @discardableResult
    public func renameFolder(_ id: UUID, to name: String) -> Bool {
        var renamed = false
        mutate { contents in
            try contents.renameFolder(id, to: name)
            renamed = true
        }
        return renamed
    }

    public func setFolderAutofill(_ id: UUID, _ autofill: Bool) {
        mutate { try $0.setFolderAutofill(id, autofill) }
    }

    public func setFolderAgents(_ id: UUID, _ agents: Bool) {
        mutate { try $0.setFolderAgents(id, agents) }
    }

    public func deleteFolder(_ id: UUID) {
        mutate { try $0.deleteFolder(id, at: now()) }
        if sidebar == .folder(id) { sidebar = .all }
    }

    public func moveItem(_ id: UUID, toFolder folderID: UUID?) {
        let date = now()
        mutate { try $0.moveItem(id, toFolder: folderID, at: date) }
    }

    public func emptyTrash() {
        mutate { $0.emptyTrash(at: now()) }
        if let selectedItemID, contents.item(id: selectedItemID) == nil { self.selectedItemID = nil }
    }

    public func changePassword(to newPassword: String, confirmation: String) async -> Bool {
        guard newPassword == confirmation else {
            errorMessage = AppError.passwordsDiffer.localizedDescription
            return false
        }
        guard let session, let secretKey else { return false }
        isWorking = true
        defer { isWorking = false }
        let iterations = self.iterations
        do {
            try MasterPassword.validateNew(newPassword)
            try await Task.detached(priority: .userInitiated) {
                try session.changePassword(to: newPassword, secretKey: secretKey, iterations: iterations)
            }.value
            contents = session.contents
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @Published public var importMessage: String?

    public func importCSV(from url: URL) {
        guard phase == .unlocked else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let result = try CSVImporter.importItems(fromCSV: text)
            var counts = (added: 0, duplicates: 0)
            mutate { contents in
                counts = CSVImporter.merge(result.items, into: &contents)
            }
            guard errorMessage == nil else { return }
            importMessage = "\(counts.added)件を取り込みました（同じ項目 \(counts.duplicates)件と空の行 \(result.skippedEmpty)件は飛ばしました）。\(url.lastPathComponent) にはパスワードが平文で入っているので、ゴミ箱に入れて空にしてください。"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func import1PUX(from url: URL) {
        guard phase == .unlocked else { return }
        do {
            let result = try OnePUXImporter.importItems(from: Data(contentsOf: url))
            var counts: (added: Int, duplicates: Int, skippedFiles: [String]) = (0, 0, [])
            let date = now()
            mutate { contents in
                counts = try OnePUXImporter.merge(result.items, into: &contents, at: date)
            }
            guard errorMessage == nil else { return }
            let files = result.skippedFiles + counts.skippedFiles
            let fileNote = files.isEmpty ? "" : "入れられなかったファイル（\(files.joined(separator: "、"))）は 1Password から別に保存してください。"
            importMessage = "\(counts.added)件を取り込みました（同じ項目 \(counts.duplicates)件は飛ばしました）。\(fileNote)\(url.lastPathComponent) にはパスワードが平文で入っているので、ゴミ箱に入れて空にしてください。"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func scanOneTimeCode(for draft: Item, texts: [String]? = nil) async throws -> OneTimeAccount {
        let found: [String]
        if let texts {
            found = texts
        } else {
            found = try await scanQRCodes()
        }
        let accounts = try OneTimeImport.scan(found).accounts
        guard let first = accounts.first else { throw OneTimeImportError.nothingFound }
        if accounts.count == 1 { return first }
        var probe = draft
        probe.category = .login
        let matching = accounts.filter { !VaultContents(items: [probe]).items(matching: $0).isEmpty }
        guard matching.count == 1 else { throw AppError.manyOneTimeCodes(accounts.count) }
        return matching[0]
    }

    public func importOneTimeCodes(texts: [String]? = nil) async {
        guard phase == .unlocked else { return }
        do {
            let found: [String]
            if let texts {
                found = texts
            } else {
                found = try await scanQRCodes()
            }
            let scan = try OneTimeImport.scan(found)
            guard phase == .unlocked else { return }
            var summary = OneTimeImportSummary()
            mutate { contents in
                summary = try contents.importOneTimeCodes(scan.accounts, at: now())
            }
            guard errorMessage == nil else { return }
            var lines = ["ワンタイムパスワードを\(scan.accounts.count)件読み取りました。"]
            if !summary.attached.isEmpty { lines.append("既存の項目に入れた: \(summary.attached.joined(separator: "、"))") }
            if !summary.created.isEmpty { lines.append("新しく作った: \(summary.created.joined(separator: "、"))") }
            if !summary.unchanged.isEmpty { lines.append("もう入っていた: \(summary.unchanged.joined(separator: "、"))") }
            if scan.skipped > 0 { lines.append("\(scan.skipped)件はカウンター式などで取り込めませんでした。") }
            importMessage = lines.joined(separator: "\n")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func showEmergencyKit() {
        emergencyKit = secretKey
    }

    public func exportAttachment(_ attachment: Attachment) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = attachment.name
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try AppModel.write(attachment, to: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    static func write(_ attachment: Attachment, to url: URL) throws {
        try writePrivate(attachment.data, to: url)
    }

    static func writePrivate(_ data: Data, to url: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: url.path) { try manager.removeItem(at: url) }
        guard manager.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    @Published public var showingExport = false
    @Published public var showingReceiveShare = false

    public func makeShareFile(for id: UUID, days: Int, includeFiles: Bool) async throws -> (data: Data, passphrase: String) {
        guard phase == .unlocked, let item = contents.item(id: id) else { throw ItemShareError.cannotShare }
        let passphrase = ItemShare.newPassphrase()
        let date = now()
        let rounds = iterations
        let data = try await Task.detached {
            try ItemShare.make(item, passphrase: passphrase, days: days, includeFiles: includeFiles, now: date, iterations: rounds)
        }.value
        return (data, passphrase)
    }

    @discardableResult
    public func receiveShare(_ data: Data, passphrase: String) async throws -> Item? {
        guard phase == .unlocked else { return nil }
        let date = now()
        let shared = try await Task.detached {
            try ItemShare.open(data, passphrase: passphrase, now: date)
        }.value
        guard phase == .unlocked else { return nil }
        var item = ItemShare.received(shared, now: date)
        item.folderID = selectedFolderID
        save(item)
        open(item.id)
        return item
    }
    @Published public var exportMessage: String?

    public func exportVault(format: ExportFormat, password: String) async throws -> VaultExportResult {
        guard phase == .unlocked, let secretKey else { throw VaultError.wrongPasswordOrSecretKey }
        let store = self.store
        let minimumIterations = self.minimumIterations
        let date = now()
        let contents = try await Task.detached(priority: .userInitiated) {
            try VaultSession.unlock(
                store: store, password: password, secretKey: secretKey, minimumIterations: minimumIterations, allowOlder: true
            ).contents
        }.value
        return try VaultExport.export(contents, as: format, at: date)
    }

    public func saveExport(_ result: VaultExportResult, to url: URL) throws {
        try AppModel.writePrivate(result.data, to: url)
        exportMessage = "\(result.summary)（\(url.lastPathComponent)）"
    }

    public func copy(_ value: String) {
        clipboard.copy(value, clearAfter: clipboardSeconds)
    }

    public var generatedPasswords: [GeneratedPassword] {
        let limit = now().addingTimeInterval(-VaultContents.generatedRetention)
        return contents.generated.filter { $0.createdAt >= limit }
    }

    public func rememberGenerated(_ value: String, site: String? = nil) {
        guard phase == .unlocked else { return }
        let date = now()
        mutate { $0.rememberGenerated(value, site: site, now: date) }
    }

    public func copyGenerated(_ value: String) {
        copy(value)
        rememberGenerated(value)
    }

    public func forgetGenerated(_ id: UUID) {
        let date = now()
        mutate { $0.forgetGenerated([id], at: date) }
    }

    public func forgetAllGenerated() {
        let date = now()
        mutate { $0.forgetAllGenerated(at: date) }
    }

    public func saveGeneratedAsLogin(_ entry: GeneratedPassword) {
        guard phase == .unlocked else { return }
        let item = contents.loginDraft(from: entry, now: now())
        save(item)
        open(item.id)
    }

    public var watchtower: WatchtowerReport {
        Watchtower.analyze(contents.items, compromisedPasswords: compromisedPasswords, twoFactor: twoFactorDirectory, breaches: breachedSites)
    }

    public var visibleItems: [Item] {
        let base: [Item]
        switch sidebar ?? .all {
        case .all: base = contents.activeItems
        case .favorites: base = contents.activeItems.filter(\.favorite)
        case .category(let category): base = contents.activeItems.filter { $0.category == category }
        case .tag(let tag): base = contents.activeItems.filter { $0.tags.contains(tag) }
        case .archive: base = contents.archivedItems
        case .trash: base = contents.deletedItems
        case .folder(let id): base = contents.items(inFolder: id)
        case .watchtower:
            let report = watchtower
            base = contents.activeItems.filter { !report.issues(for: $0.id).isEmpty }
        }
        let search = SearchQuery(searchText)
        return usage.sorted(base.filter(search.matches), by: itemSort)
    }

    public func quickAccessItems(query: String, app bundleID: String? = nil) -> [Item] {
        let search = SearchQuery(query)
        return usage.quickAccess(contents.activeItems.filter(search.matches), query: query, app: bundleID)
    }

    public func rememberedItem(forApp bundleID: String?) -> UUID? {
        usage.rememberedItem(forApp: bundleID)
    }

    public func forgetApp(_ bundleID: String) {
        usage.forgetApp(bundleID)
        saveUsage()
    }

    public var selectedItem: Item? {
        selectedItemID.flatMap { contents.item(id: $0) }
    }

    public func checkBreaches() async {
        let passwords = Array(Set(contents.activeItems.filter { $0.category != .sshKey && !$0.category.usesPIN }.map(\.password).filter { !$0.isEmpty }))
        var found: Set<String> = []
        breachCheck = .running(done: 0, total: passwords.count)
        do {
            for (index, password) in passwords.enumerated() {
                if try await PwnedPasswords.check(password) > 0 {
                    found.insert(password)
                }
                guard phase == .unlocked else { return }
                breachCheck = .running(done: index + 1, total: passwords.count)
            }
            compromisedPasswords = found
            breachCheck = .finished(Date())
        } catch {
            breachCheck = .failed(error.localizedDescription)
        }
    }

    public var twoFactorCacheURL: URL {
        store.supportDirectory.appendingPathComponent("2fa-directory.json")
    }

    func loadCachedTwoFactor() {
        guard let data = try? Data(contentsOf: twoFactorCacheURL),
              let directory = try? TwoFactorDirectory(parsing: data)
        else { return }
        twoFactorDirectory = directory
    }

    public func checkTwoFactor(refresh: Bool = false) async {
        twoFactorCheck = .running(done: 0, total: 1)
        let url = twoFactorCacheURL
        if !refresh,
           let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) < TwoFactorDirectory.maxAge,
           let data = try? Data(contentsOf: url),
           let directory = try? TwoFactorDirectory(parsing: data) {
            twoFactorDirectory = directory
            twoFactorCheck = .finished(modified)
            return
        }
        do {
            let data = try await fetchTwoFactorList()
            let directory = try TwoFactorDirectory(parsing: data)
            try? AppModel.writePrivate(data, to: url)
            twoFactorDirectory = directory
            twoFactorCheck = .finished(Date())
        } catch {
            twoFactorCheck = .failed(error.localizedDescription)
        }
    }

    public var breachCacheURL: URL {
        store.supportDirectory.appendingPathComponent("breaches.json")
    }

    func loadCachedBreaches() {
        guard let data = try? Data(contentsOf: breachCacheURL),
              let sites = try? BreachedSites(parsing: data)
        else { return }
        breachedSites = sites
    }

    public func checkSiteBreaches(refresh: Bool = false) async {
        siteBreachCheck = .running(done: 0, total: 1)
        let url = breachCacheURL
        if !refresh,
           let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) < BreachedSites.maxAge,
           let data = try? Data(contentsOf: url),
           let sites = try? BreachedSites(parsing: data) {
            breachedSites = sites
            siteBreachCheck = .finished(modified)
            return
        }
        do {
            let data = try await fetchBreachList()
            let sites = try BreachedSites(parsing: data)
            try? AppModel.writePrivate(data, to: url)
            breachedSites = sites
            siteBreachCheck = .finished(Date())
        } catch {
            siteBreachCheck = .failed(error.localizedDescription)
        }
    }

    nonisolated public static func downloadBreachList() async throws -> Data {
        var request = URLRequest(url: URL(string: BreachedSites.endpoint)!)
        request.setValue("password-manager", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    nonisolated public static func downloadTwoFactorList() async throws -> Data {
        var request = URLRequest(url: URL(string: TwoFactorDirectory.endpoint)!)
        request.setValue("password-manager", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    public func startMonitoring() {
        let workspace = NSWorkspace.shared.notificationCenter
        let lockOnSleep: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.defaults.bool(forKey: SettingsKey.lockOnSleep) else { return }
                self.lock()
            }
        }
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: lockOnSleep))
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: lockOnSleep))
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main, using: lockOnSleep
        ))
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reloadFromDisk() }
        })
        updateAgentServer()
        updateSSHAgentServer()
        refreshEnvMounts()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkIdle()
                self?.refreshEnvMounts()
            }
        }
    }

    lazy var envMountService = EnvMountService(authorize: { [weak self] mount in
        let done = DispatchSemaphore(value: 0)
        let answer = EnvMountAnswer()
        Task { @MainActor in
            defer { done.signal() }
            guard let self, self.phase == .unlocked else { return }
            let name = (mount.path as NSString).abbreviatingWithTildeInPath
            do {
                try await self.biometrics.authorize(reason: "\(name) を読むアプリに値を渡す")
                answer.allowed = true
            } catch {}
        }
        done.wait()
        return answer.allowed
    })

    public var envMountListURL: URL {
        store.supportDirectory.appendingPathComponent(EnvMountList.fileName)
    }

    func syncEnvMounts() {
        envMountService.update(phase == .unlocked ? contents : nil)
    }

    public func refreshEnvMounts() {
        let listed = (try? Data(contentsOf: envMountListURL)).map(EnvMountList.decode) ?? []
        if phase == .unlocked {
            if Set(listed) != Set(contents.envMounts.map(\.path)) {
                reloadFromDisk()
            }
            envMountService.refresh()
        } else {
            envMountService.serveWhileLocked(listed)
        }
    }

    public func unmountEnv(_ path: String) {
        guard let mount = contents.envMounts.first(where: { $0.path == path }) else { return }
        mutate { contents in
            contents.envMounts.removeAll { $0.path == path }
        }
        guard !contents.envMounts.contains(where: { $0.path == path }) else { return }
        do {
            let list = try EnvMountList.encode(contents.envMounts)
            FileManager.default.createFile(atPath: envMountListURL.path, contents: list, attributes: [.posixPermissions: 0o600])
            if EnvMountFile.kind(of: path) == .pipe {
                try FileManager.default.removeItem(atPath: path)
                FileManager.default.createFile(atPath: path, contents: Data(mount.template.utf8), attributes: [.posixPermissions: 0o600])
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        envMountService.refresh()
    }

    func checkIdle() {
        refreshLockState()
        guard phase == .unlocked, autoLockMinutes > 0 else { return }
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        if idle >= TimeInterval(autoLockMinutes * 60) {
            lock()
        }
    }

    public func updateAgentServer() {
        guard cliIntegrationEnabled, phase != .setup else {
            agentServer?.stop()
            agentServer = nil
            agentGrants = [:]
            agentProblem = nil
            return
        }
        guard agentServer == nil else { return }
        let server = AgentServer(path: AgentSocket.defaultPath(for: store)) { [weak self] request, peer, respond in
            Task { @MainActor in
                guard let self else {
                    respond(AgentResponse(status: .locked))
                    return
                }
                respond(await self.handleAgentRequest(request, from: peer))
            }
        }
        do {
            try server.start()
            agentServer = server
            agentProblem = nil
        } catch {
            agentProblem = error.localizedDescription
        }
    }

    public func handleAgentRequest(_ request: AgentRequest, from peer: AgentPeer) async -> AgentResponse {
        guard cliIntegrationEnabled, phase == .unlocked else { return AgentResponse(status: .locked) }
        let shell = terminalSession(peer)
        let terminal = request.agent.map {
            TerminalSession(key: shell.key + AppModel.agentGrantSuffix, name: "\(shell.name)（\(String($0.prefix(40)))）")
        } ?? shell
        if request.kind == .status {
            return AgentResponse(status: .ok, message: hasValidGrant(terminal.key) ? AppModel.grantedStatus : AppModel.notGrantedStatus)
        }
        let response = await answerAgentRequest(request, terminal: terminal)
        recordAgentActivity(request, response: response, terminal: terminal)
        return response
    }

    var agentActivityStore: AgentActivityStore? {
        session.map { AgentActivityStore(directory: store.supportDirectory, vaultKeyData: $0.vaultKeyData) }
    }

    func recordAgentActivity(_ request: AgentRequest, response: AgentResponse, terminal: TerminalSession) {
        guard let activityStore = agentActivityStore else { return }
        let date = now()
        let activity = AgentActivity(request, response: response, requester: terminal.name, contents: contents, at: date)
        if let log = try? activityStore.append(activity, now: date) {
            agentActivity = log
        }
    }

    public func loadAgentActivity() {
        agentActivity = agentActivityStore?.load() ?? AgentActivityLog()
    }

    public func clearAgentActivity() {
        agentActivityStore?.removeAll()
        agentActivity = AgentActivityLog()
    }

    func answerAgentRequest(_ request: AgentRequest, terminal: TerminalSession) async -> AgentResponse {
        let fresh = !hasValidGrant(terminal.key)
        if fresh {
            let purpose: String
            switch request.kind {
            case .save: purpose = "からログインを保管庫に保存する"
            case .passkeyCreate: purpose = "からパスキーを保管庫に保存する"
            case .metadata: purpose = "に保管庫を使わせる（まずは値を除いた項目の一覧）"
            case .store: purpose = "から保管庫に値を保存する"
            case .ask: purpose = "から、値を入れて保存するよう求められている"
            default: purpose = "に保管庫の値を渡す"
            }
            guard await approve(terminal, reason: "\(terminal.name) の「\(request.command.prefix(80))」\(purpose)") else {
                return AgentResponse(status: .denied, message: "Password Manager で許可されなかった")
            }
        }
        guard phase == .unlocked else { return AgentResponse(status: .locked) }
        reloadFromDisk()
        guard phase == .unlocked else { return AgentResponse(status: .locked) }
        let date = now()
        agentGrants[terminal.key]?.lastUsed = date
        if let refusal = contents.agentRefusal(for: request) { return refusal }
        if request.agent != nil, let refusal = await scopeAgentGrant(request, terminal: terminal, fresh: fresh) {
            return refusal
        }
        if request.kind == .save {
            return saveFromAgent(request, at: date)
        }
        if request.kind == .store || request.kind == .ask {
            return await storeFromAgent(request, terminal: terminal)
        }
        if request.kind == .copyCode {
            return copyCodeForAgent(request, at: date)
        }
        if request.kind == .passkeyCreate || request.kind == .passkeyGet {
            let site = request.url.flatMap(WebAuthn.site(of:))?.host ?? "このサイト"
            let reason = request.kind == .passkeyCreate ? "\(site) のパスキーを作って保存する" : "\(site) にパスキーでサインインする"
            do {
                try await biometrics.authorize(reason: reason)
            } catch {
                return AgentResponse(status: .denied, message: "Password Manager で許可されなかった", errorName: "NotAllowedError")
            }
            guard phase == .unlocked else { return AgentResponse(status: .locked) }
            if request.kind == .passkeyCreate {
                return saveFromAgent(request, at: now()) { AgentResponse.creatingPasskey(request, in: &$0, at: $1) }
            }
        }
        if request.kind == .fillForm,
           let card = request.itemID.flatMap(UUID.init(uuidString:)).flatMap({ contents.item(id: $0) }),
           card.isActive, card.category == .creditCard {
            do {
                try await biometrics.authorize(reason: "Chrome にカード「\(card.title.prefix(40))」を入力する")
            } catch {
                return AgentResponse(status: .denied, message: "Password Manager で許可されなかった")
            }
            guard phase == .unlocked else { return AgentResponse(status: .locked) }
        }
        return AgentResponse.answering(request, in: contents, at: date)
    }

    func copyCodeForAgent(_ request: AgentRequest, at date: Date) -> AgentResponse {
        guard defaults.bool(forKey: SettingsKey.copyCodeAfterFill) else {
            return AgentResponse(status: .error, message: "ワンタイムパスワードのコピーは設定で切ってある")
        }
        let answer = AgentResponse.answering(request, in: contents, at: date)
        guard answer.status == .ok, let code = answer.credentials?.oneTimeCode,
              let id = request.itemID.flatMap(UUID.init(uuidString:))
        else { return answer }
        copy(code, from: id)
        let seconds = clipboardSeconds
        let tail = seconds > 0 ? "（\(seconds)秒で消える）" : ""
        return AgentResponse(status: .ok, message: "ワンタイムパスワードをコピーした\(tail)")
    }

    func saveFromAgent(
        _ request: AgentRequest,
        at date: Date,
        change: (inout VaultContents, Date) -> AgentResponse = { _, _ in AgentResponse(status: .error) }
    ) -> AgentResponse {
        guard let session else { return AgentResponse(status: .locked) }
        var response = AgentResponse(status: .error, message: "依頼の形が違う")
        do {
            try session.modify { latest in
                let before = latest
                response = request.kind == .save ? AgentResponse.saving(request, in: &latest, at: date) : change(&latest, date)
                if response.status != .ok || latest == before { throw AgentSaveRejected() }
            }
        } catch is AgentSaveRejected {
        } catch {
            response = AgentResponse(status: .error, message: error.localizedDescription)
        }
        contents = session.contents
        return response
    }

    func storeFromAgent(_ request: AgentRequest, terminal: TerminalSession) async -> AgentResponse {
        guard request.references.count == 1, let text = request.references.first,
              let reference = try? SecretReference(parsing: text) else {
            return AgentResponse(status: .error, message: "保存する場所を pm://項目/フィールド で1つ渡す")
        }
        let replacing = contents.hasValue(at: reference)
        let command = String(request.command.prefix(80))
        var stored = request
        if request.kind == .ask {
            let ask = SecretAsk(
                requester: terminal.name, command: command, item: reference.item, field: reference.field,
                note: request.name.map { String($0.prefix(200)) }, replacing: replacing
            )
            guard let value = await askSecret(ask), !value.isEmpty else {
                return AgentResponse(status: .denied, message: "値は入れられなかった")
            }
            stored.value = value
            stored.create = true
        } else if replacing {
            do {
                try await biometrics.authorize(reason: "\(terminal.name) の「\(command)」が \(reference.item) の \(reference.field) を上書きする")
            } catch {
                return AgentResponse(status: .denied, message: "Password Manager で上書きを許可されなかった")
            }
        }
        guard phase == .unlocked else { return AgentResponse(status: .locked) }
        return saveFromAgent(stored, at: now()) { AgentResponse.storing(stored, in: &$0, at: $1) }
    }

    public static let agentGrantSuffix = "#agent"

    func scopeAgentGrant(_ request: AgentRequest, terminal: TerminalSession, fresh: Bool) async -> AgentResponse? {
        let used = request.readsValues ? contents.referencedItems(of: request) : []
        if fresh || agentGrants[terminal.key]?.items == nil {
            agentGrants[terminal.key]?.items = Set(used.map(\.id))
            return nil
        }
        let allowed = agentGrants[terminal.key]?.items ?? []
        let added = used.filter { !allowed.contains($0.id) }
        guard !added.isEmpty else { return nil }
        let titles = added.map { "「\($0.title)」" }.joined()
        do {
            try await biometrics.authorize(reason: "\(terminal.name) が新しく\(titles)の値を使う")
        } catch {
            return AgentResponse(status: .denied, message: "\(titles)を使うのは Password Manager で許可されなかった。許可した項目はこれまでどおり使える")
        }
        guard phase == .unlocked, agentGrants[terminal.key] != nil else { return AgentResponse(status: .locked) }
        agentGrants[terminal.key]?.items?.formUnion(added.map(\.id))
        return nil
    }

    public func agentGrantItemTitles(_ grant: AgentGrant) -> [String]? {
        grant.items.map { ids in ids.compactMap { contents.item(id: $0)?.title }.sorted() }
    }

    public static let grantedStatus = "このターミナルは許可済み"
    public static let notGrantedStatus = "このターミナルはまだ許可していない（最初に使うとき Touch ID などで聞く）"

    func hasValidGrant(_ key: String) -> Bool {
        guard let grant = agentGrants[key] else { return false }
        let date = now()
        if date.timeIntervalSince(grant.lastUsed) > AppModel.agentIdleLimit
            || date.timeIntervalSince(grant.grantedAt) > AppModel.agentMaxAge {
            agentGrants[key] = nil
            return false
        }
        return true
    }

    func approve(_ terminal: TerminalSession, reason: String) async -> Bool {
        if let pending = pendingAgentApprovals[terminal.key] {
            return await pending.value
        }
        let task = Task { () -> Bool in
            do {
                try await self.biometrics.authorize(reason: reason)
                return true
            } catch {
                return false
            }
        }
        pendingAgentApprovals[terminal.key] = task
        let approved = await task.value
        pendingAgentApprovals[terminal.key] = nil
        if approved, phase == .unlocked {
            let date = now()
            agentGrants[terminal.key] = AgentGrant(session: terminal, grantedAt: date, lastUsed: date)
        }
        return approved && phase == .unlocked
    }

    public func revokeAgentGrants() {
        agentGrants = agentGrants.filter { $0.key.hasPrefix(AppModel.sshGrantPrefix) }
    }

    public static let sshGrantPrefix = "ssh:"

    public var cliAgentGrants: [AgentGrant] {
        agentGrants.filter { !$0.key.hasPrefix(AppModel.sshGrantPrefix) }.map(\.value)
    }

    public var sshAgentGrants: [AgentGrant] {
        agentGrants.filter { $0.key.hasPrefix(AppModel.sshGrantPrefix) }.map(\.value)
    }

    public func revokeSSHAgentGrants() {
        agentGrants = agentGrants.filter { !$0.key.hasPrefix(AppModel.sshGrantPrefix) }
    }

    public var sshKeys: [(item: Item, key: SSHKey)] {
        contents.activeItems.compactMap { item in item.sshKey.map { (item: item, key: $0) } }
    }

    public func updateSSHAgentServer() {
        guard sshAgentEnabled, phase != .setup else {
            sshAgentServer?.stop()
            sshAgentServer = nil
            revokeSSHAgentGrants()
            sshAgentProblem = nil
            return
        }
        guard sshAgentServer == nil else { return }
        let server = SSHAgentServer(path: sshAgentPath) { [weak self] request, peer, respond in
            Task { @MainActor in
                guard let self else {
                    respond(SSHAgentProtocol.failureReply)
                    return
                }
                respond(await self.handleSSHAgentRequest(request, from: peer))
            }
        }
        do {
            try server.start()
            sshAgentServer = server
            sshAgentProblem = nil
        } catch {
            sshAgentProblem = error.localizedDescription
        }
    }

    public func handleSSHAgentRequest(_ request: SSHAgentRequest, from peer: AgentPeer) async -> Data {
        guard sshAgentEnabled, phase == .unlocked else {
            if case .requestIdentities = request { return SSHAgentProtocol.identities([]) }
            return SSHAgentProtocol.failureReply
        }
        switch request {
        case .requestIdentities:
            reloadFromDisk()
            guard phase == .unlocked else { return SSHAgentProtocol.identities([]) }
            return SSHAgentProtocol.identities(sshKeys.map { $0.key })
        case let .sign(keyBlob, data, _):
            reloadFromDisk()
            guard phase == .unlocked,
                  let match = sshKeys.first(where: { $0.key.publicKeyBlob == keyBlob })
            else { return SSHAgentProtocol.failureReply }
            let terminal = terminalSession(peer)
            let grant = TerminalSession(key: AppModel.sshGrantPrefix + terminal.key, name: terminal.name + "（SSH）")
            if !hasValidGrant(grant.key) {
                guard await approve(grant, reason: "\(terminal.name) が SSH 鍵「\(match.item.title)」を使う") else {
                    return SSHAgentProtocol.failureReply
                }
            }
            guard phase == .unlocked, let signature = try? match.key.signature(for: data) else {
                return SSHAgentProtocol.failureReply
            }
            agentGrants[grant.key]?.lastUsed = now()
            return SSHAgentProtocol.signed(signature)
        case .unsupported:
            return SSHAgentProtocol.failureReply
        }
    }

    public func prepareForQuit() {
        agentServer?.stop()
        agentServer = nil
        sshAgentServer?.stop()
        sshAgentServer = nil
        clipboard.clearNowIfOwned()
        forgetQuickUnlock()
        lock()
    }
}

struct AgentSaveRejected: Error {}

final class EnvMountAnswer: @unchecked Sendable {
    var allowed = false
}

public struct LargeTypeRequest: Identifiable, Equatable {
    public let id = UUID()
    public let label: String
    public let value: String
}
