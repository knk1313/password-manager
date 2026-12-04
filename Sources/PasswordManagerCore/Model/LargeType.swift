import Foundation

public enum LargeTypeKind: Sendable, Equatable {
    case letter
    case digit
    case symbol
    case space
}

public struct LargeTypeCell: Sendable, Equatable, Identifiable {
    public var id: Int { position }
    public var position: Int
    public var character: String
    public var kind: LargeTypeKind
}

public enum LargeType {
    public static let perRow = 12

    public static func cells(for value: String) -> [LargeTypeCell] {
        value.enumerated().map { offset, character in
            LargeTypeCell(position: offset + 1, character: display(character), kind: kind(of: character))
        }
    }

    public static func rows(for value: String) -> [[LargeTypeCell]] {
        let all = cells(for: value)
        return stride(from: 0, to: all.count, by: perRow).map { Array(all[$0..<min($0 + perRow, all.count)]) }
    }

    static func kind(of character: Character) -> LargeTypeKind {
        if character.isWhitespace { return .space }
        if character.isASCII && character.isNumber { return .digit }
        if character.isLetter { return .letter }
        return .symbol
    }

    static func display(_ character: Character) -> String {
        character == " " ? "␣" : character.isWhitespace ? "·" : String(character)
    }
}
