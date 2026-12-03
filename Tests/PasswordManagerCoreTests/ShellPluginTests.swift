import XCTest
@testable import PasswordManagerCore

final class ShellPluginTests: XCTestCase {
    func testPluginsAreFoundByNameAndExecutable() {
        XCTAssertEqual(Set(ShellPlugin.all.map(\.name)).count, ShellPlugin.all.count)
        let executables = ShellPlugin.all.flatMap(\.executables)
        XCTAssertEqual(Set(executables).count, executables.count)
        XCTAssertEqual(ShellPlugin.named("GH")?.title, "GitHub CLI")
        XCTAssertNil(ShellPlugin.named("dummy-cli"))
        XCTAssertEqual(ShellPlugin.forExecutable("/opt/homebrew/bin/gh")?.name, "gh")
        XCTAssertEqual(ShellPlugin.forExecutable("fly")?.name, "flyctl")
        XCTAssertEqual(ShellPlugin.forExecutable("hf")?.name, "huggingface-cli")
        XCTAssertNil(ShellPlugin.forExecutable("git"))
    }

    func testReferencesUseDefaultFieldsAndOverrides() throws {
        let aws = try XCTUnwrap(ShellPlugin.named("aws"))
        let defaults = try ShellPluginConfig.references(for: aws, item: "Dummy AWS", fields: [:])
        XCTAssertEqual(defaults["AWS_ACCESS_KEY_ID"]?.description, "pm://Dummy%20AWS/username")
        XCTAssertEqual(defaults["AWS_SECRET_ACCESS_KEY"]?.description, "pm://Dummy%20AWS/password")

        let gh = try XCTUnwrap(ShellPlugin.named("gh"))
        let custom = try ShellPluginConfig.references(for: gh, item: "tokens/work", fields: ["GH_TOKEN": "GITHUB_TOKEN"])
        XCTAssertEqual(custom["GH_TOKEN"], SecretReference(item: "tokens/work", field: "GITHUB_TOKEN"))
        XCTAssertThrowsError(try ShellPluginConfig.references(for: gh, item: "x", fields: ["GITHUB_TOKEN": "password"])) {
            XCTAssertEqual($0 as? ShellPluginError, .unknownVariable("gh", "GITHUB_TOKEN"))
        }
    }

    func testConfigRoundTripsAndListsAliases() throws {
        var config = ShellPluginConfig()
        XCTAssertEqual(config.aliases, [])
        let gh = try XCTUnwrap(ShellPlugin.named("gh"))
        let fly = try XCTUnwrap(ShellPlugin.named("flyctl"))
        config.set(gh, references: try ShellPluginConfig.references(for: gh, item: "tokens/work", fields: [:]))
        config.set(fly, references: try ShellPluginConfig.references(for: fly, item: "Fly", fields: [:]))
        let parsed = try ShellPluginConfig(parsing: config.encoded())
        XCTAssertEqual(parsed, config)
        XCTAssertEqual(parsed.references(for: gh)?["GH_TOKEN"], SecretReference(item: "tokens/work", field: "password"))
        XCTAssertEqual(parsed.aliases, [
            "alias gh='pm plugin run -- gh'",
            "alias flyctl='pm plugin run -- flyctl'",
            "alias fly='pm plugin run -- fly'",
        ])
        XCTAssertNil(parsed.references(for: try XCTUnwrap(ShellPlugin.named("aws"))))

        var cleared = parsed
        XCTAssertTrue(cleared.clear(gh))
        XCTAssertFalse(cleared.clear(gh))
        XCTAssertEqual(cleared.aliases, ["alias flyctl='pm plugin run -- flyctl'", "alias fly='pm plugin run -- fly'"])
    }

    func testConfigRejectsAnythingButKnownReferences() {
        let bad = [
            "{",
            #"{"version":2,"plugins":{}}"#,
            #"{"version":1,"plugins":{"dummy-cli":{"TOKEN":"pm://a/b"}}}"#,
            #"{"version":1,"plugins":{"GH":{"GH_TOKEN":"pm://a/b"}}}"#,
            #"{"version":1,"plugins":{"gh":{"PATH":"pm://a/b"}}}"#,
            #"{"version":1,"plugins":{"gh":{"GH_TOKEN":"dummy-plain-token"}}}"#,
        ]
        for text in bad {
            XCTAssertThrowsError(try ShellPluginConfig(parsing: Data(text.utf8)), text)
        }
        let big = Data(repeating: 0x20, count: ShellPluginConfig.maxBytes + 1)
        XCTAssertThrowsError(try ShellPluginConfig(parsing: big))
        XCTAssertNoThrow(try ShellPluginConfig(parsing: Data(#"{"version":1,"plugins":{}}"#.utf8)))
    }
}
