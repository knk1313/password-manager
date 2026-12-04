import Foundation

public struct WatchtowerScore: Equatable, Sendable {
    public let value: Int
    public let counted: Int

    public init(value: Int, counted: Int) {
        self.value = value
        self.counted = counted
    }

    public static let maximum = 1000

    public var label: String {
        switch value {
        case 900...: return "とても良い"
        case 700..<900: return "良い"
        case 500..<700: return "普通"
        case 300..<500: return "弱い"
        default: return "とても弱い"
        }
    }

    public var summary: String {
        "\(value) / \(WatchtowerScore.maximum)（\(label)、パスワード \(counted)件）"
    }

    static let strengthPoints: [Double] = [0, 0.25, 0.5, 0.8, 1]
    static let reusedCap = 0.3

    public static func counts(_ item: Item) -> Bool {
        item.isActive && !item.password.isEmpty && item.category != .secureNote && item.category != .sshKey
            && !item.category.usesPIN
    }

    public static func points(for item: Item, report: WatchtowerReport) -> Double {
        if report.compromised.contains(item.id) { return 0 }
        var points: Double
        if item.category == .apiCredential || item.watchtowerIgnored.contains(.weak) {
            points = 1
        } else {
            let score = PasswordStrength.evaluate(item.password).score
            points = strengthPoints[min(max(score, 0), strengthPoints.count - 1)]
        }
        if report.reused.contains(where: { $0.contains(item.id) }) { points = min(points, reusedCap) }
        if report.breachedSites.contains(item.id) { points = min(points, reusedCap) }
        return points
    }

    public static func compute(_ items: [Item], report: WatchtowerReport) -> WatchtowerScore? {
        let counted = items.filter(counts)
        guard !counted.isEmpty else { return nil }
        let total = counted.reduce(0.0) { $0 + points(for: $1, report: report) }
        let value = Int((total / Double(counted.count) * Double(maximum)).rounded())
        return WatchtowerScore(value: value, counted: counted.count)
    }
}
