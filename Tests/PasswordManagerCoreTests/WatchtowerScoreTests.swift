import XCTest
@testable import PasswordManagerCore

final class WatchtowerScoreTests: XCTestCase {
    let strong = "dummy-Kettle-Orange-4471-Lamp"

    func score(_ items: [Item], compromised: Set<String> = []) -> WatchtowerScore? {
        WatchtowerScore.compute(items, report: Watchtower.analyze(items, compromisedPasswords: compromised))
    }

    func testStrongUniquePasswordsScoreFull() {
        let items = [
            Item(category: .login, title: "Dummy A", password: strong),
            Item(category: .login, title: "Dummy B", password: strong + "-x"),
            Item(category: .apiCredential, title: "Dummy Token", password: "dummy-token"),
        ]
        XCTAssertEqual(score(items), WatchtowerScore(value: 1000, counted: 3))
        XCTAssertEqual(score(items)?.label, "とても良い")
        XCTAssertEqual(score(items)?.summary, "1000 / 1000（とても良い、パスワード 3件）")
    }

    func testWeakReusedAndCompromisedLowerTheScore() {
        let weak = Item(category: .login, title: "Dummy Weak", password: "password")
        let reusedA = Item(category: .login, title: "Dummy Reused A", password: strong)
        let reusedB = Item(category: .login, title: "Dummy Reused B", password: strong)
        let leaked = Item(category: .login, title: "Dummy Leaked", password: strong + "-leaked")
        let result = score([weak, reusedA, reusedB, leaked], compromised: [strong + "-leaked"])
        XCTAssertEqual(result?.counted, 4)
        XCTAssertEqual(result?.value, 150)
        XCTAssertEqual(result?.label, "とても弱い")
    }

    func testNotesKeysPINsAndDeletedItemsAreNotCounted() {
        let note = Item(category: .secureNote, title: "Dummy Note", password: "x")
        let bank = Item(category: .bankAccount, title: "Dummy Bank", password: "1234")
        var deleted = Item(category: .login, title: "Dummy Deleted", password: "password")
        deleted.deletedAt = Date()
        let empty = Item(category: .login, title: "Dummy Empty")
        XCTAssertNil(score([note, bank, deleted, empty]))
    }

    func testIgnoredWarningsDoNotCount() {
        var weak = Item(category: .login, title: "Dummy Kiosk", password: "password")
        weak.watchtowerIgnored = [.weak]
        var first = Item(category: .login, title: "Dummy A", password: strong)
        first.watchtowerIgnored = [.reused]
        var second = Item(category: .login, title: "Dummy B", password: strong)
        second.watchtowerIgnored = [.reused]
        XCTAssertEqual(score([weak, first, second])?.value, 1000)
    }

    func testIgnoringReuseOnOneItemStillCountsItOnTheOther() {
        var first = Item(category: .login, title: "Dummy A", password: strong)
        first.watchtowerIgnored = [.reused]
        let second = Item(category: .login, title: "Dummy B", password: strong)
        XCTAssertEqual(score([first, second])?.value, 650)
    }

    func testLabelsFollowTheBands() {
        XCTAssertEqual(WatchtowerScore(value: 900, counted: 1).label, "とても良い")
        XCTAssertEqual(WatchtowerScore(value: 899, counted: 1).label, "良い")
        XCTAssertEqual(WatchtowerScore(value: 500, counted: 1).label, "普通")
        XCTAssertEqual(WatchtowerScore(value: 300, counted: 1).label, "弱い")
        XCTAssertEqual(WatchtowerScore(value: 0, counted: 1).label, "とても弱い")
    }
}
