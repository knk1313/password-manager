import Foundation

public struct CSVError: Error, Equatable, LocalizedError {
    public let reason: String
    public var errorDescription: String? { reason }
}

public enum CSV {
    public static func parse(_ text: String) throws -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var fieldStarted = false
        var iterator = Array(text.unicodeScalars.map(Character.init)).makeIterator()
        var pending: Character? = nil

        func next() -> Character? {
            if let c = pending {
                pending = nil
                return c
            }
            return iterator.next()
        }

        while let c = next() {
            if inQuotes {
                if c == "\"" {
                    if let following = next() {
                        if following == "\"" {
                            field.append("\"")
                        } else {
                            inQuotes = false
                            pending = following
                        }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
                continue
            }
            switch c {
            case "\"" where !fieldStarted:
                inQuotes = true
                fieldStarted = true
            case ",":
                row.append(field)
                field = ""
                fieldStarted = false
            case "\r":
                if let following = next(), following != "\n" { pending = following }
                row.append(field)
                rows.append(row)
                row = []
                field = ""
                fieldStarted = false
            case "\n":
                row.append(field)
                rows.append(row)
                row = []
                field = ""
                fieldStarted = false
            default:
                field.append(c)
                fieldStarted = true
            }
        }
        if inQuotes { throw CSVError(reason: "引用符が閉じていない") }
        if fieldStarted || !row.isEmpty || !field.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }
}

public struct CSVImportResult: Equatable, Sendable {
    public var items: [Item]
    public var skippedEmpty: Int
}

public enum CSVImporter {
    static let synonyms: [String: [String]] = [
        "title": ["title", "name", "account", "item name"],
        "url": ["url", "login_uri", "website", "web site", "urls", "login url"],
        "username": ["username", "login_username", "user name", "login", "email", "login name"],
        "password": ["password", "login_password"],
        "notes": ["notes", "note", "extra", "comments"],
        "totp": ["otpauth", "login_totp", "totp", "otp", "one-time password"],
        "favorite": ["favorite", "favourite"],
        "tags": ["tags", "folder", "grouping"],
        "type": ["type"],
        "archived": ["archived"],
    ]

    public static func importItems(fromCSV text: String, now: Date = Date()) throws -> CSVImportResult {
        var body = text
        if body.hasPrefix("\u{FEFF}") { body.removeFirst() }
        let rows = try CSV.parse(body)
        guard let header = rows.first else { throw CSVError(reason: "中身が空") }
        let normalized = header.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        var columns: [String: Int] = [:]
        for (key, names) in synonyms {
            for name in names {
                if let index = normalized.firstIndex(of: name) {
                    columns[key] = index
                    break
                }
            }
        }
        guard columns["password"] != nil || columns["notes"] != nil else {
            throw CSVError(reason: "password の列が見つからない。1Password・Apple パスワード・Chrome・Bitwarden・Firefox の CSV に対応している")
        }
        var result = CSVImportResult(items: [], skippedEmpty: 0)
        for row in rows.dropFirst() {
            func value(_ key: String) -> String {
                guard let index = columns[key], row.indices.contains(index) else { return "" }
                return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let password = value("password")
            let notes = value("notes")
            let username = value("username")
            let url = value("url")
            let totp = value("totp")
            if password.isEmpty && notes.isEmpty && username.isEmpty && totp.isEmpty {
                result.skippedEmpty += 1
                continue
            }
            let type = value("type").lowercased()
            let category: ItemCategory
            if type == "note" || type == "securenote" || type == "secure note" {
                category = .secureNote
            } else if url.isEmpty && username.isEmpty && password.isEmpty {
                category = .secureNote
            } else if url.isEmpty && username.isEmpty {
                category = .password
            } else {
                category = .login
            }
            let urls = url.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
                .map(String.init).filter { !$0.isEmpty }
            let tags = value("tags").split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "/" })
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let favorite = ["1", "true", "yes"].contains(value("favorite").lowercased())
            let archived = ["1", "true", "yes"].contains(value("archived").lowercased())
            var title = value("title")
            if title.isEmpty {
                title = urls.first.flatMap { URL(string: $0)?.host } ?? (username.isEmpty ? "無題" : username)
            }
            result.items.append(Item(
                category: category,
                title: title,
                username: username,
                password: password,
                urls: urls,
                notes: notes,
                totp: totp,
                tags: tags,
                favorite: favorite,
                createdAt: now,
                archivedAt: archived ? now : nil
            ))
        }
        return result
    }

    public static func isDuplicate(_ item: Item, of existing: Item) -> Bool {
        existing.title == item.title && existing.username == item.username
            && existing.password == item.password && existing.urls == item.urls
    }

    @discardableResult
    public static func merge(_ items: [Item], into contents: inout VaultContents) -> (added: Int, duplicates: Int) {
        var added = 0
        var duplicates = 0
        for item in items {
            if contents.items.contains(where: { !$0.isDeleted && isDuplicate(item, of: $0) }) {
                duplicates += 1
            } else {
                var copy = item
                copy.folderID = contents.normalizedFolderID(item.folderID)
                contents.add(copy)
                added += 1
            }
        }
        return (added, duplicates)
    }
}
