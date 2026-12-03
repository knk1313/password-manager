import Foundation

public enum AutofillBehavior: String, Codable, CaseIterable, Sendable {
    case anywhere
    case host
    case never

    public var label: String {
        switch self {
        case .anywhere: return "このサイトのどこでも入力する"
        case .host: return "このホストだけで入力する"
        case .never: return "このサイトでは入力しない"
        }
    }

    public var shortLabel: String {
        switch self {
        case .anywhere: return "サイト全体"
        case .host: return "このホストだけ"
        case .never: return "入力しない"
        }
    }
}

public enum URLMatcher {
    struct Parsed: Equatable {
        var scheme: String
        var host: String
    }

    static func parse(_ text: String) -> Parsed? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: withScheme),
              let scheme = components.scheme?.lowercased(),
              var host = components.host?.lowercased(),
              !host.isEmpty
        else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return Parsed(scheme: scheme, host: host)
    }

    public static func isFillable(_ pageURL: String) -> Bool {
        guard let page = parse(pageURL), pageURL.contains("://") else { return false }
        return page.scheme == "https" || page.scheme == "http"
    }

    public static func isSecure(_ pageURL: String) -> Bool {
        guard isFillable(pageURL), let page = parse(pageURL) else { return false }
        return page.scheme == "https"
    }

    public static func matches(_ item: Item, pageURL: String, forFilling: Bool = true) -> Bool {
        guard isFillable(pageURL), let page = parse(pageURL) else { return false }
        if forFilling && item.autofill == .never { return false }
        let exactHost = item.autofill == .host
        for text in item.urls {
            guard let saved = parse(text), saved.scheme == "https" || saved.scheme == "http" else { continue }
            let sameHost = page.host == saved.host
            guard sameHost || (!exactHost && page.host.hasSuffix("." + saved.host)) else { continue }
            if saved.scheme == "https" && page.scheme != "https" { continue }
            return true
        }
        return false
    }

    public static func items(in contents: VaultContents, for pageURL: String, forFilling: Bool = true) -> [Item] {
        contents.browserItems
            .filter { matches($0, pageURL: pageURL, forFilling: forFilling) }
            .sorted {
                if $0.favorite != $1.favorite { return $0.favorite }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
    }
}
