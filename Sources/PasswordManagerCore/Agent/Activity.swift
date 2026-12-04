#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public struct AgentActivity: Codable, Equatable, Sendable, Identifiable {
    public enum Outcome: String, Codable, Sendable {
        case allowed
        case denied
        case failed
        case locked

        public init(_ status: AgentResponse.Status) {
            switch status {
            case .ok: self = .allowed
            case .denied: self = .denied
            case .error: self = .failed
            case .locked: self = .locked
            }
        }

        public var label: String {
            switch self {
            case .allowed: return "許可"
            case .denied: return "拒否"
            case .failed: return "失敗"
            case .locked: return "ロック中"
            }
        }
    }

    public static let commandLimit = 200
    public static let messageLimit = 200

    public var id: UUID
    public var date: Date
    public var requester: String
    public var command: String
    public var kind: String
    public var targets: [String]
    public var outcome: Outcome
    public var message: String?

    public init(
        id: UUID = UUID(), date: Date, requester: String, command: String, kind: String,
        targets: [String] = [], outcome: Outcome, message: String? = nil
    ) {
        self.id = id
        self.date = date
        self.requester = requester
        self.command = String(command.prefix(AgentActivity.commandLimit))
        self.kind = kind
        self.targets = targets
        self.outcome = outcome
        self.message = message.map { String($0.prefix(AgentActivity.messageLimit)) }
    }

    public init(_ request: AgentRequest, response: AgentResponse, requester: String, contents: VaultContents, at date: Date) {
        let kind = request.kind ?? .resolve
        let outcome = Outcome(response.status)
        self.init(
            date: date,
            requester: requester,
            command: request.command,
            kind: AgentActivity.label(kind),
            targets: AgentActivity.targets(of: request, kind: kind, in: contents),
            outcome: outcome,
            message: outcome == .allowed ? nil : response.message
        )
    }

    public static func label(_ kind: AgentRequest.Kind) -> String {
        switch kind {
        case .resolve: return "値を渡す"
        case .metadata: return "項目の一覧（値なし）"
        case .list: return "ログインの候補"
        case .fill: return "ログインを入力"
        case .file: return "添付ファイル"
        case .save: return "ログインを保存"
        case .listForms: return "フォームの候補"
        case .fillForm: return "フォームを入力"
        case .passkeyList: return "パスキーの候補"
        case .passkeyGet: return "パスキーでサインイン"
        case .passkeyCreate: return "パスキーを保存"
        case .copyCode: return "ワンタイムパスワードをコピー"
        case .store: return "値を保存"
        case .ask: return "値の入力を頼む"
        case .status: return "状態の確認"
        }
    }

    static func targets(of request: AgentRequest, kind: AgentRequest.Kind, in contents: VaultContents) -> [String] {
        switch kind {
        case .resolve, .store, .ask:
            return request.references
        case .metadata, .status:
            return []
        case .fill, .fillForm, .copyCode, .file:
            let title = request.itemID.flatMap(UUID.init(uuidString:)).flatMap { contents.item(id: $0) }?.title
            let name = kind == .file ? request.name : nil
            return [title ?? "見つからない項目", name].compactMap { $0 }.map { String($0.prefix(120)) }
        case .list, .listForms, .save, .passkeyList, .passkeyGet, .passkeyCreate:
            guard let text = request.url, let host = URL(string: text)?.host else { return [] }
            return [host]
        }
    }

    public var targetText: String {
        targets.joined(separator: ", ")
    }
}

public struct AgentActivityLog: Codable, Equatable, Sendable {
    public static let maxEntries = 1000
    public static let retention: TimeInterval = 90 * 24 * 60 * 60

    public var entries: [AgentActivity]

    public init(entries: [AgentActivity] = []) {
        self.entries = entries
    }

    public mutating func append(_ activity: AgentActivity, now: Date) {
        let index = entries.firstIndex { $0.date <= activity.date } ?? entries.endIndex
        entries.insert(activity, at: index)
        prune(now: now)
    }

    public mutating func prune(now: Date) {
        entries.removeAll { $0.date < now.addingTimeInterval(-AgentActivityLog.retention) }
        if entries.count > AgentActivityLog.maxEntries {
            entries.removeLast(entries.count - AgentActivityLog.maxEntries)
        }
    }

    public func filtered(requester: String? = nil, since: Date? = nil) -> [AgentActivity] {
        entries.filter { entry in
            if let since, entry.date < since { return false }
            if let requester, !requester.isEmpty,
               entry.requester.range(of: requester, options: [.caseInsensitive]) == nil,
               entry.command.range(of: requester, options: [.caseInsensitive]) == nil {
                return false
            }
            return true
        }
    }
}

public struct AgentActivityStore {
    public static let fileName = "agent-activity.sealed"
    static let aad = Data("pm-agent-activity-v1".utf8)

    public let url: URL
    let key: SymmetricKey

    public init(directory: URL, vaultKeyData: Data) {
        url = directory.appendingPathComponent(AgentActivityStore.fileName)
        key = SymmetricKey(data: HKDFSHA256.derive(inputKeyMaterial: vaultKeyData, salt: Data("pm-agent-activity".utf8), info: "agent-activity"))
    }

    public func load() -> AgentActivityLog {
        guard let raw = try? Data(contentsOf: url),
              let sealed = try? JSONDecoder().decode(SealedData.self, from: raw),
              let plain = try? AEAD.open(sealed, key: key, aad: AgentActivityStore.aad),
              let log = try? JSONDecoder.usage.decode(AgentActivityLog.self, from: plain)
        else { return AgentActivityLog() }
        return log
    }

    public func save(_ log: AgentActivityLog) throws {
        let plain = try JSONEncoder.usage.encode(log)
        let sealed = try AEAD.seal(plain, key: key, aad: AgentActivityStore.aad)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(sealed).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    @discardableResult
    public func append(_ activity: AgentActivity, now: Date) throws -> AgentActivityLog {
        var log = load()
        log.append(activity, now: now)
        try save(log)
        return log
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: url)
    }
}
