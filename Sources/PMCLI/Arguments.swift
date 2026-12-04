import Foundation

struct UsageError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct ParsedArguments {
    var positionals: [String] = []
    var values: [String: [String]] = [:]
    var flags: Set<String> = []
    var afterDoubleDash: [String]? = nil

    func value(_ name: String) -> String? { values[name]?.last }
    func all(_ name: String) -> [String] { values[name] ?? [] }
    func has(_ name: String) -> Bool { flags.contains(name) }
}

func parseArguments(_ args: [String], values valueNames: Set<String> = [], flags flagNames: Set<String> = []) throws -> ParsedArguments {
    var parsed = ParsedArguments()
    var index = 0
    while index < args.count {
        let arg = args[index]
        if arg == "--" {
            parsed.afterDoubleDash = Array(args[(index + 1)...])
            break
        }
        if arg.hasPrefix("--") {
            var name = String(arg.dropFirst(2))
            var inlineValue: String? = nil
            if let eq = name.firstIndex(of: "=") {
                inlineValue = String(name[name.index(after: eq)...])
                name = String(name[..<eq])
            }
            if valueNames.contains(name) {
                if let v = inlineValue {
                    parsed.values[name, default: []].append(v)
                } else {
                    guard index + 1 < args.count else { throw UsageError(message: "--\(name) に値がない") }
                    parsed.values[name, default: []].append(args[index + 1])
                    index += 1
                }
            } else if flagNames.contains(name), inlineValue == nil {
                parsed.flags.insert(name)
            } else {
                throw UsageError(message: "知らないオプション: --\(name)")
            }
        } else {
            parsed.positionals.append(arg)
        }
        index += 1
    }
    return parsed
}
