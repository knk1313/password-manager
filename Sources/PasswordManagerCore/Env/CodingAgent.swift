import Foundation

public enum CodingAgent {
    struct Marker {
        let name: String
        let variable: String
        let value: String?
    }

    static let markers: [Marker] = [
        Marker(name: "Claude Code", variable: "CLAUDECODE", value: nil),
        Marker(name: "Claude Code", variable: "CLAUDE_CODE_ENTRYPOINT", value: nil),
        Marker(name: "OpenCode", variable: "OPENCODE", value: nil),
        Marker(name: "Codex", variable: "CODEX_THREAD_ID", value: nil),
        Marker(name: "Gemini CLI", variable: "GEMINI_CLI", value: "1"),
        Marker(name: "Qwen Code", variable: "QWEN_CODE", value: "1"),
        Marker(name: "Amp", variable: "AMP_CURRENT_THREAD_ID", value: nil),
        Marker(name: "Auggie", variable: "AUGMENT_AGENT", value: "1"),
        Marker(name: "Crush", variable: "CRUSH", value: "1"),
    ]

    public static let variable = "PM_AGENT"

    public static func detect(_ environment: [String: String]) -> String? {
        if let forced = environment[variable]?.trimmingCharacters(in: .whitespaces), !forced.isEmpty,
           !["0", "false", "no"].contains(forced.lowercased()) {
            return ["1", "true", "yes"].contains(forced.lowercased()) ? "AI エージェント" : forced
        }
        for marker in markers {
            guard let value = environment[marker.variable], !value.isEmpty else { continue }
            if let expected = marker.value, value != expected { continue }
            return marker.name
        }
        return nil
    }
}
