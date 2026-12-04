import Foundation

public struct Folder: Codable, Hashable, Identifiable, Sendable {
    public static let personalName = "個人"
    public static let maxNameLength = 50

    public var id: UUID
    public var name: String
    public var autofill: Bool
    public var agents: Bool
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, autofill: Bool = true, agents: Bool = true, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.autofill = autofill
        self.agents = agents
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        autofill = try container.decodeIfPresent(Bool.self, forKey: .autofill) ?? true
        agents = try container.decodeIfPresent(Bool.self, forKey: .agents) ?? true
        createdAt = try container.decode(Date.self, forKey: .createdAt)
    }
}

public enum FolderError: Error, Equatable, LocalizedError {
    case badName(String)
    case duplicateName(String)
    case notFound(String)
    case notEmpty(String, Int)
    case personal

    public var errorDescription: String? {
        switch self {
        case .badName(let name): return "フォルダの名前「\(name)」は使えない（空・/ を含む・\(Folder.maxNameLength)文字を超えるものは不可）"
        case .duplicateName(let name): return "フォルダ「\(name)」はもうある"
        case .notFound(let name): return "フォルダ「\(name)」がない"
        case .notEmpty(let name, let count): return "フォルダ「\(name)」に項目が\(count)件ある。先に移すか削除する"
        case .personal: return "「\(Folder.personalName)」は名前を変えたり消したりできない"
        }
    }
}

extension VaultContents {
    public var sortedFolders: [Folder] {
        folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func folder(id: UUID?) -> Folder? {
        guard let id else { return nil }
        return folders.first { $0.id == id }
    }

    public func folder(named name: String) -> Folder? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return folders.first { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    public func resolveFolder(_ name: String) throws -> UUID? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.caseInsensitiveCompare(Folder.personalName) == .orderedSame { return nil }
        guard let folder = self.folder(named: trimmed) else { throw FolderError.notFound(trimmed) }
        return folder.id
    }

    public func folderName(of item: Item) -> String {
        folder(id: item.folderID)?.name ?? Folder.personalName
    }

    public func isInBrowser(_ item: Item) -> Bool {
        item.isActive && (folder(id: item.folderID)?.autofill ?? true)
    }

    public var browserItems: [Item] { activeItems.filter(isInBrowser) }

    public func isForAgents(_ item: Item) -> Bool {
        folder(id: item.folderID)?.agents ?? true
    }

    public func forAgents() -> VaultContents {
        var copy = self
        copy.items = items.filter(isForAgents)
        return copy
    }

    public func referencedItems(of request: AgentRequest) -> [Item] {
        var items: [Item] = request.references
            .compactMap { try? SecretReference(parsing: $0) }
            .compactMap { try? find($0.item) }
        if let id = request.itemID.flatMap(UUID.init(uuidString:)), let item = item(id: id) {
            items.append(item)
        }
        var seen = Set<UUID>()
        return items.filter { seen.insert($0.id).inserted }
    }

    public func agentRefusal(for request: AgentRequest) -> AgentResponse? {
        guard request.agent != nil else { return nil }
        guard let item = referencedItems(of: request).first(where: { !isForAgents($0) }) else { return nil }
        return AgentResponse(status: .denied, message: "「\(item.title)」はエージェントに使わせないフォルダ「\(folderName(of: item))」にある")
    }

    public func items(inFolder id: UUID?) -> [Item] {
        activeItems.filter { normalizedFolderID($0.folderID) == id }
    }

    public func normalizedFolderID(_ id: UUID?) -> UUID? {
        folder(id: id)?.id
    }

    func checkedName(_ name: String, excluding id: UUID? = nil) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), trimmed.count <= Folder.maxNameLength,
              !trimmed.contains(where: \.isNewline) else {
            throw FolderError.badName(trimmed)
        }
        if trimmed.caseInsensitiveCompare(Folder.personalName) == .orderedSame {
            throw FolderError.duplicateName(trimmed)
        }
        if let other = folder(named: trimmed), other.id != id {
            throw FolderError.duplicateName(trimmed)
        }
        return trimmed
    }

    @discardableResult
    public mutating func createFolder(named name: String, autofill: Bool = true, at date: Date = Date()) throws -> Folder {
        let folder = Folder(name: try checkedName(name), autofill: autofill, createdAt: date)
        folders.append(folder)
        return folder
    }

    public mutating func renameFolder(_ id: UUID, to name: String) throws {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { throw FolderError.notFound(id.uuidString) }
        folders[index].name = try checkedName(name, excluding: id)
    }

    public mutating func setFolderAutofill(_ id: UUID, _ autofill: Bool) throws {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { throw FolderError.notFound(id.uuidString) }
        folders[index].autofill = autofill
    }

    public mutating func setFolderAgents(_ id: UUID, _ agents: Bool) throws {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { throw FolderError.notFound(id.uuidString) }
        folders[index].agents = agents
    }

    public mutating func deleteFolder(_ id: UUID, at date: Date = Date()) throws {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { throw FolderError.notFound(id.uuidString) }
        let remaining = items.filter { $0.folderID == id && !$0.isDeleted }.count
        guard remaining == 0 else { throw FolderError.notEmpty(folders[index].name, remaining) }
        for position in items.indices where items[position].folderID == id {
            items[position].folderID = nil
        }
        folders.remove(at: index)
        recordRemoval([id], at: date)
    }

    public mutating func moveItem(_ id: UUID, toFolder folderID: UUID?, at date: Date = Date()) throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else { throw VaultError.itemNotFound(id.uuidString) }
        if let folderID, folder(id: folderID) == nil { throw FolderError.notFound(folderID.uuidString) }
        guard items[index].folderID != folderID else { return }
        items[index].folderID = folderID
        items[index].updatedAt = date
    }
}

extension VaultContents {
    public func folderPath(_ reference: String) -> (folderID: UUID?, title: String)? {
        guard let slash = reference.firstIndex(of: "/") else { return nil }
        let prefix = String(reference[..<slash])
        let title = String(reference[reference.index(after: slash)...])
        guard !title.isEmpty else { return nil }
        if prefix.caseInsensitiveCompare(Folder.personalName) == .orderedSame { return (nil, title) }
        guard let folder = self.folder(named: prefix) else { return nil }
        return (folder.id, title)
    }

    public func splitFolderPath(_ reference: String) -> (folderID: UUID?, title: String) {
        folderPath(reference) ?? (nil, reference)
    }
}
