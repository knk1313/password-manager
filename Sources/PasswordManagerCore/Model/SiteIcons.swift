#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public enum SiteIcons {
    public static let maxAge: TimeInterval = 30 * 24 * 60 * 60
    public static let retryAfter: TimeInterval = 7 * 24 * 60 * 60
    public static let maxBytes = 256 * 1024
    static let privateSuffixes = [".local", ".lan", ".internal", ".home", ".localhost", ".test", ".invalid", ".example"]

    public static func host(for item: Item) -> String? {
        guard !item.isDeleted else { return nil }
        for url in item.urls {
            if let host = host(of: url) { return host }
        }
        return nil
    }

    public static func host(of text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: withScheme),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              var host = components.host?.lowercased(), !host.isEmpty
        else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard host.allSatisfy({ allowed.contains($0) }), host.contains("."),
              !host.hasPrefix("."), !host.hasPrefix("-"), host != "localhost"
        else { return nil }
        if host.split(separator: ".").allSatisfy({ $0.allSatisfy(\.isNumber) }) { return nil }
        if privateSuffixes.contains(where: { host.hasSuffix($0) }) { return nil }
        return host
    }

    public static func candidates(for host: String) -> [URL] {
        ["apple-touch-icon.png", "favicon.ico"].compactMap { URL(string: "https://\(host)/\($0)") }
    }

    public static func isImage(_ data: Data) -> Bool {
        guard data.count >= 8, data.count <= maxBytes else { return false }
        let head = [UInt8](data.prefix(8))
        let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        if head == png { return true }
        if head[0] == 0x00, head[1] == 0x00, head[2] == 0x01, head[3] == 0x00 { return true }
        if head[0] == 0xFF, head[1] == 0xD8, head[2] == 0xFF { return true }
        if head.starts(with: Array("GIF8".utf8)) { return true }
        return false
    }
}

public struct SiteIconCache {
    public let directory: URL
    let key: SymmetricKey
    let nameKey: Data

    public init(directory: URL, vaultKeyData: Data) {
        self.directory = directory
        let material = HKDFSHA256.derive(inputKeyMaterial: vaultKeyData, salt: Data("pm-site-icons".utf8), info: "site-icons", length: 64)
        key = SymmetricKey(data: material.prefix(32))
        nameKey = Data(material.suffix(32))
    }

    public func fileURL(for host: String) -> URL {
        let name = Digest.sha256Hex(nameKey + Data(host.utf8))
        return directory.appendingPathComponent(name).appendingPathExtension("icon")
    }

    public func image(for host: String) -> Data? {
        guard let data = read(host), !data.isEmpty else { return nil }
        return data
    }

    public func needsDownload(_ host: String, now: Date) -> Bool {
        let url = fileURL(for: host)
        guard let saved = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              let data = read(host)
        else { return true }
        let limit = data.isEmpty ? SiteIcons.retryAfter : SiteIcons.maxAge
        return now.timeIntervalSince(saved) >= limit
    }

    public func store(_ image: Data?, for host: String, at date: Date) throws {
        let plain = image.flatMap { SiteIcons.isImage($0) ? $0 : nil } ?? Data()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = fileURL(for: host)
        let sealed = try AEAD.seal(plain, key: key, aad: Data(url.lastPathComponent.utf8))
        try JSONEncoder().encode(sealed).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: date], ofItemAtPath: url.path)
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    func read(_ host: String) -> Data? {
        let url = fileURL(for: host)
        guard let raw = try? Data(contentsOf: url),
              let sealed = try? JSONDecoder().decode(SealedData.self, from: raw)
        else { return nil }
        return try? AEAD.open(sealed, key: key, aad: Data(url.lastPathComponent.utf8))
    }
}
