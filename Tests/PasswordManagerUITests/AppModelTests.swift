import AppKit
import PasswordManagerCore
@testable import PasswordManagerUI
import XCTest

final class FakeBiometrics: BiometricAuthenticator {
    var isAvailable = true
    var succeeds = true
    var prompts = 0

    func authenticate(reason: String) async throws {
        prompts += 1
        if !succeeds { throw CancellationError() }
    }
}

@MainActor
final class AppModelTests: XCTestCase {
    let password = "dummy-orange-kettle-42"
    var directory: URL!
    var secretKeys: InMemorySecretKeyStore!
    var defaults: UserDefaults!
    var biometrics: FakeBiometrics!
    var pasteboard: NSPasteboard!
    var revisions: InMemoryRevisionStore!

    override func setUp() async throws {
        revisions = InMemoryRevisionStore()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-ui-\(UUID().uuidString)")
        secretKeys = InMemorySecretKeyStore()
        let suite = "pm-ui-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        biometrics = FakeBiometrics()
        pasteboard = NSPasteboard(name: NSPasteboard.Name("pm-ui-tests-\(UUID().uuidString)"))
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }

    func makeModel() -> AppModel {
        AppModel(
            store: VaultStore(url: directory.appendingPathComponent("vault.pmvault"), revisions: revisions),
            secretKeys: secretKeys,
            defaults: defaults,
            iterations: 1000,
            minimumIterations: 1000,
            biometrics: biometrics,
            clipboard: ClipboardManager(pasteboard: pasteboard)
        )
    }

    func makeUnlockedModel() async -> AppModel {
        let model = makeModel()
        await model.createVault(password: password, confirmation: password)
        model.emergencyKit = nil
        return model
    }

    func testOneTimeCodesFromScannedQRCodes() async throws {
        let model = await makeUnlockedModel()
        let github = Item(category: .login, title: "GitHub", username: "dummy-user", password: "dummy-pass", urls: ["https://github.com"])
        model.save(github)
        let codes = [
            "otpauth://totp/GitHub:dummy-user?secret=JBSWY3DPEHPK3PXP&issuer=GitHub",
            "otpauth://totp/Dummy%20Forum:dummy-someone?secret=KRSXG5CTMVRXEZLU",
        ]

        let picked = try await model.scanOneTimeCode(for: github, texts: codes)
        XCTAssertEqual(picked.displayName, "GitHub")
        let single = try await model.scanOneTimeCode(for: Item(category: .login, title: ""), texts: [codes[1]])
        XCTAssertEqual(single.displayName, "Dummy Forum")
        do {
            _ = try await model.scanOneTimeCode(for: Item(category: .login, title: "Other"), texts: codes)
            XCTFail("2つから選べないはず")
        } catch {}
        do {
            _ = try await model.scanOneTimeCode(for: github, texts: [])
            XCTFail("何もないはず")
        } catch {}

        await model.importOneTimeCodes(texts: codes)
        XCTAssertNil(model.errorMessage)
        XCTAssertTrue(model.importMessage?.contains("既存の項目に入れた: GitHub") == true, model.importMessage ?? "")
        XCTAssertNotNil(TOTPConfiguration(parsing: model.contents.item(id: github.id)?.totp ?? ""))
        XCTAssertTrue(model.contents.items.contains { $0.title == "Dummy Forum" })
    }

    func testOlderVaultAsksBeforeOpening() async throws {
        let model = await makeUnlockedModel()
        model.save(Item(category: .password, title: "A", password: "dummy-a"))
        let vaultURL = directory.appendingPathComponent("vault.pmvault")
        let older = try Data(contentsOf: vaultURL)
        model.save(Item(category: .password, title: "B", password: "dummy-b"))
        model.lock()
        try older.write(to: vaultURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultURL.path)

        await model.unlock(password: password)
        XCTAssertEqual(model.phase, .locked)
        XCTAssertNotNil(model.olderVaultMessage)
        model.rejectOlderVault()
        XCTAssertEqual(model.phase, .locked)
        XCTAssertNil(model.olderVaultMessage)

        await model.unlock(password: password)
        model.acceptOlderVault()
        XCTAssertEqual(model.phase, .unlocked)
        XCTAssertEqual(model.contents.items.map(\.title), ["A"])
        model.lock()
        await model.unlock(password: password)
        XCTAssertEqual(model.phase, .unlocked)
        XCTAssertNil(model.olderVaultMessage)
    }

    func testBackupAndRestoreFromSettings() async throws {
        let model = await makeUnlockedModel()
        model.save(Item(category: .password, title: "A", password: "dummy-a"))
        model.makeSnapshot()
        let snapshot = try XCTUnwrap(model.snapshots.first)
        model.save(Item(category: .password, title: "B", password: "dummy-b"))
        XCTAssertEqual(model.contents.items.count, 2)

        model.restore(snapshot)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.contents.items.map(\.title), ["A"])
        XCTAssertEqual(model.snapshots.count, 3)
    }

    func testStartsInSetupWithoutVault() {
        XCTAssertEqual(makeModel().phase, .setup)
    }

    func testCreateVaultUnlocksAndShowsEmergencyKit() async throws {
        let model = makeModel()
        await model.createVault(password: password, confirmation: password)
        XCTAssertEqual(model.phase, .unlocked)
        XCTAssertNotNil(model.emergencyKit)
        XCTAssertNil(model.errorMessage)
        let file = try VaultStore(url: directory.appendingPathComponent("vault.pmvault")).read()
        XCTAssertEqual(try secretKeys.load(vaultID: file.vaultID), model.emergencyKit)
    }

    func testCreateVaultRejectsMismatchAndWeakPasswords() async {
        let model = makeModel()
        await model.createVault(password: password, confirmation: "dummy-other-kettle-42")
        XCTAssertEqual(model.phase, .setup)
        XCTAssertNotNil(model.errorMessage)
        await model.createVault(password: "short", confirmation: "short")
        XCTAssertEqual(model.phase, .setup)
    }

    func testLockClearsContentsAndUnlockRestoresThem() async {
        let model = await makeUnlockedModel()
        model.save(Item(category: .login, title: "Dummy Mail", username: "dummy@example.com", password: "dummy-pass-1"))
        model.lock()
        XCTAssertEqual(model.phase, .locked)
        XCTAssertTrue(model.contents.items.isEmpty)
        XCTAssertNil(model.selectedItemID)

        await model.unlock(password: "dummy-wrong-kettle-42")
        XCTAssertEqual(model.phase, .locked)
        XCTAssertNotNil(model.errorMessage)

        await model.unlock(password: password)
        XCTAssertEqual(model.phase, .unlocked)
        XCTAssertEqual(model.contents.items.map(\.title), ["Dummy Mail"])
    }

    func testNewMacNeedsTypedSecretKeyAndRemembersIt() async throws {
        let model = await makeUnlockedModel()
        let key = try XCTUnwrap(model.secretKey)
        model.lock()
        secretKeys = InMemorySecretKeyStore()
        let fresh = makeModel()
        XCTAssertEqual(fresh.phase, .locked)
        XCTAssertTrue(fresh.needsSecretKey)

        await fresh.unlock(password: password)
        XCTAssertEqual(fresh.phase, .locked)
        await fresh.unlock(password: password, secretKeyText: "P1-NOT-A-KEY")
        XCTAssertEqual(fresh.phase, .locked)

        await fresh.unlock(password: password, secretKeyText: key.formatted.lowercased())
        XCTAssertEqual(fresh.phase, .unlocked)
        fresh.lock()
        XCTAssertFalse(fresh.needsSecretKey)
    }

    func testQuickUnlockUsesBiometricsUntilQuit() async {
        let model = await makeUnlockedModel()
        model.lock()
        XCTAssertTrue(model.quickUnlockAvailable)

        biometrics.succeeds = false
        await model.unlockWithBiometrics()
        XCTAssertEqual(model.phase, .locked)

        biometrics.succeeds = true
        await model.unlockWithBiometrics()
        XCTAssertEqual(model.phase, .unlocked)
        XCTAssertEqual(biometrics.prompts, 2)

        model.prepareForQuit()
        XCTAssertEqual(model.phase, .locked)
        XCTAssertFalse(model.quickUnlockAvailable)
    }

    func testQuickUnlockIsOffWhenTouchIDDisabledOrUnavailable() async {
        defaults.set(false, forKey: SettingsKey.touchID)
        let model = await makeUnlockedModel()
        model.lock()
        XCTAssertFalse(model.quickUnlockAvailable)

        defaults.set(true, forKey: SettingsKey.touchID)
        biometrics.isAvailable = false
        let other = await makeUnlockedModelInFreshDirectory()
        other.lock()
        XCTAssertFalse(other.quickUnlockAvailable)
    }

    func makeUnlockedModelInFreshDirectory() async -> AppModel {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-ui-\(UUID().uuidString)")
        return await makeUnlockedModel()
    }

    func testSidebarFiltersAndSearch() async {
        let model = await makeUnlockedModel()
        model.save(Item(category: .login, title: "Dummy Bank", password: "dummy-pass-1", tags: ["money"], favorite: true))
        model.save(Item(category: .apiCredential, title: "Dummy Token", password: "dummy-token-1"))
        model.save(Item(category: .secureNote, title: "Dummy Note"))
        model.save(Item(category: .login, title: "Dummy Shop", password: "dummy-pass-1", urls: ["http://shop.example.com"]))
        let note = model.contents.items.first { $0.title == "Dummy Note" }!
        model.setArchived(note.id, true)

        func titles(_ selection: SidebarSelection) -> [String] {
            model.sidebar = selection
            return model.visibleItems.map(\.title)
        }
        XCTAssertEqual(titles(.all), ["Dummy Bank", "Dummy Shop", "Dummy Token"])
        XCTAssertEqual(titles(.favorites), ["Dummy Bank"])
        XCTAssertEqual(titles(.category(.apiCredential)), ["Dummy Token"])
        XCTAssertEqual(titles(.tag("money")), ["Dummy Bank"])
        XCTAssertEqual(titles(.archive), ["Dummy Note"])
        XCTAssertEqual(titles(.watchtower), ["Dummy Bank", "Dummy Shop"])

        model.sidebar = .all
        model.searchText = "shop"
        XCTAssertEqual(model.visibleItems.map(\.title), ["Dummy Shop"])
    }

    func testQuickAccessPutsFavoritesFirstAndSkipsArchived() async {
        let model = await makeUnlockedModel()
        model.save(Item(category: .login, title: "Alpha Dummy"))
        model.save(Item(category: .login, title: "Zulu Dummy", favorite: true))
        model.save(Item(category: .login, title: "Mike Dummy"))
        let mike = model.contents.items.first { $0.title == "Mike Dummy" }!
        model.setArchived(mike.id, true)
        XCTAssertEqual(model.quickAccessItems(query: "dummy").map(\.title), ["Zulu Dummy", "Alpha Dummy"])
    }

    func testEditKeepsPasswordHistoryAndDeleteRemoves() async throws {
        let model = await makeUnlockedModel()
        let item = Item(category: .login, title: "Dummy Site", password: "dummy-old-pass")
        model.save(item)
        XCTAssertEqual(model.selectedItemID, item.id)
        var edited = try XCTUnwrap(model.contents.item(id: item.id))
        edited.password = "dummy-new-pass"
        model.save(edited)
        XCTAssertEqual(model.contents.item(id: item.id)?.passwordHistory.map(\.value), ["dummy-old-pass"])

        model.toggleFavorite(item.id)
        XCTAssertEqual(model.contents.item(id: item.id)?.favorite, true)

        model.setArchived(item.id, true)
        model.deletePermanently(item.id)
        XCTAssertNil(model.contents.item(id: item.id))
        XCTAssertNil(model.selectedItemID)
    }

    func testAttachmentsSaveWithinLimitsAndExport() async throws {
        let model = await makeUnlockedModel()
        var item = Item(category: .document, title: "Dummy files")
        item.attachments = [try Attachment(name: ".env", data: Data("DUMMY=dummy-value\n".utf8))]
        model.save(item)
        XCTAssertEqual(model.contents.item(id: item.id)?.attachments.map(\.name), [".env"])
        XCTAssertNil(model.errorMessage)

        var tooMuch = try XCTUnwrap(model.contents.item(id: item.id))
        for index in 0..<5 {
            tooMuch.attachments.append(try Attachment(name: "dummy-\(index).bin", data: Data(count: Attachment.maxBytes)))
        }
        model.save(tooMuch)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.contents.item(id: item.id)?.attachments.count, 1)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pm-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("dummy-old".utf8).write(to: url)
        try AppModel.write(try XCTUnwrap(model.contents.item(id: item.id)?.attachments.first), to: url)
        XCTAssertEqual(try Data(contentsOf: url), Data("DUMMY=dummy-value\n".utf8))
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }

    func testTwoFactorListIsFetchedOnceAndCached() async throws {
        let fetcher = FakeTwoFactorFetcher(Data(#"{"example.com":{"methods":["totp"],"documentation":"https://example.com/2fa"}}"#.utf8))
        let model = AppModel(
            store: VaultStore(url: directory.appendingPathComponent("vault.pmvault"), revisions: revisions),
            secretKeys: secretKeys,
            defaults: defaults,
            iterations: 1000,
            minimumIterations: 1000,
            biometrics: biometrics,
            clipboard: ClipboardManager(pasteboard: pasteboard),
            fetchTwoFactorList: { try fetcher.fetch() }
        )
        await model.createVault(password: password, confirmation: password)
        model.emergencyKit = nil
        let item = Item(category: .login, title: "Dummy", username: "dummy-user", password: "dummy-pass-1", urls: ["https://www.example.com/login"])
        model.save(item)
        XCTAssertTrue(model.watchtower.twoFactorAvailable.isEmpty)

        await model.checkTwoFactor()
        XCTAssertEqual(fetcher.calls, 1)
        XCTAssertEqual(model.watchtower.twoFactorSite[item.id], "example.com")
        model.sidebar = .watchtower
        XCTAssertTrue(model.visibleItems.contains { $0.id == item.id })
        let permissions = try FileManager.default.attributesOfItem(atPath: model.twoFactorCacheURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)

        await model.checkTwoFactor()
        XCTAssertEqual(fetcher.calls, 1)
        await model.checkTwoFactor(refresh: true)
        XCTAssertEqual(fetcher.calls, 2)

        var withCode = try XCTUnwrap(model.contents.item(id: item.id))
        withCode.totp = "otpauth://totp/Dummy?secret=JBSWY3DPEHPK3PXP"
        model.save(withCode)
        XCTAssertTrue(model.watchtower.twoFactorAvailable.isEmpty)

        fetcher.failing = true
        await model.checkTwoFactor(refresh: true)
        guard case .failed = model.twoFactorCheck else { return XCTFail("\(model.twoFactorCheck)") }
        XCTAssertNotNil(model.twoFactorDirectory)
    }

    func testBreachedSitesAreFetchedOnceAndFlagOldPasswords() async throws {
        let fetcher = FakeTwoFactorFetcher(Data(#"[{"Name":"DummyShop","Title":"Dummy Shop","Domain":"dummy-shop.test","BreachDate":"2999-01-01","DataClasses":["Passwords"],"IsVerified":true}]"#.utf8))
        let model = AppModel(
            store: VaultStore(url: directory.appendingPathComponent("vault.pmvault"), revisions: revisions),
            secretKeys: secretKeys,
            defaults: defaults,
            iterations: 1000,
            minimumIterations: 1000,
            biometrics: biometrics,
            clipboard: ClipboardManager(pasteboard: pasteboard),
            fetchBreachList: { try fetcher.fetch() }
        )
        await model.createVault(password: password, confirmation: password)
        model.emergencyKit = nil
        let item = Item(category: .login, title: "Dummy", username: "dummy-user", password: "dummy-pass-1", urls: ["https://www.dummy-shop.test/login"])
        model.save(item)
        XCTAssertTrue(model.watchtower.breachedSites.isEmpty)

        await model.checkSiteBreaches()
        XCTAssertEqual(fetcher.calls, 1)
        XCTAssertEqual(model.watchtower.siteBreach[item.id]?.name, "DummyShop")
        model.sidebar = .watchtower
        XCTAssertTrue(model.visibleItems.contains { $0.id == item.id })
        let permissions = try FileManager.default.attributesOfItem(atPath: model.breachCacheURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)

        await model.checkSiteBreaches()
        XCTAssertEqual(fetcher.calls, 1)
        fetcher.failing = true
        await model.checkSiteBreaches(refresh: true)
        guard case .failed = model.siteBreachCheck else { return XCTFail("\(model.siteBreachCheck)") }
        XCTAssertNotNil(model.breachedSites)
    }

    func testRecentlyUsedItemsComeFirstAndSurviveLocking() async throws {
        let model = await makeUnlockedModel()
        let alpha = Item(category: .password, title: "Alpha", password: "dummy-alpha")
        let bravo = Item(category: .password, title: "Bravo", password: "dummy-bravo")
        model.save(alpha)
        model.save(bravo)
        XCTAssertEqual(model.quickAccessItems(query: "").map(\.title), ["Alpha", "Bravo"])

        model.copy("dummy-bravo", from: bravo.id)
        XCTAssertEqual(model.quickAccessItems(query: "").map(\.title), ["Bravo", "Alpha"])
        XCTAssertEqual(model.visibleItems.map(\.title), ["Alpha", "Bravo"])
        model.itemSort = .recentlyUsed
        XCTAssertEqual(model.visibleItems.map(\.title), ["Bravo", "Alpha"])
        XCTAssertEqual(defaults.string(forKey: SettingsKey.itemSort), "recentlyUsed")
        let permissions = try FileManager.default.attributesOfItem(atPath: model.usageURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        XCTAssertFalse(try String(contentsOf: model.usageURL, encoding: .utf8).contains("Bravo"))

        model.lock()
        XCTAssertTrue(model.usage.lastUsed.isEmpty)
        await model.unlock(password: password)
        XCTAssertEqual(model.phase, .unlocked)
        XCTAssertEqual(model.quickAccessItems(query: "").map(\.title), ["Bravo", "Alpha"])
        XCTAssertEqual(makeModel().itemSort, .recentlyUsed)
    }

    func testGeneratedPasswordsAreKeptUntilSavedOrForgotten() async throws {
        let model = await makeUnlockedModel()
        model.copyGenerated("dummy-generated-one")
        model.rememberGenerated("dummy-generated-two", site: "https://dummy.example.com/join")
        XCTAssertEqual(model.generatedPasswords.map(\.value), ["dummy-generated-two", "dummy-generated-one"])

        let entry = try XCTUnwrap(model.generatedPasswords.first)
        model.saveGeneratedAsLogin(entry)
        let saved = try XCTUnwrap(model.contents.activeItems.first { $0.password == "dummy-generated-two" })
        XCTAssertEqual(saved.title, "dummy.example.com")
        XCTAssertEqual(model.selectedItemID, saved.id)
        XCTAssertTrue(model.contents.isSaved(entry))

        model.lock()
        model.rememberGenerated("dummy-while-locked")
        await model.unlock(password: password)
        XCTAssertEqual(model.generatedPasswords.count, 2)

        model.forgetGenerated(entry.id)
        XCTAssertEqual(model.generatedPasswords.map(\.value), ["dummy-generated-one"])
        model.forgetAllGenerated()
        XCTAssertTrue(model.generatedPasswords.isEmpty)
    }

    func testSiteIconsAreFetchedOnceAndKeptEncrypted() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data("dummy-icon".utf8)
        let fetched = Box<[String]>([])
        let model = AppModel(
            store: VaultStore(url: directory.appendingPathComponent("vault.pmvault"), revisions: revisions),
            secretKeys: secretKeys,
            defaults: defaults,
            iterations: 1000,
            minimumIterations: 1000,
            biometrics: biometrics,
            clipboard: ClipboardManager(pasteboard: pasteboard),
            fetchSiteIcon: { host in
                fetched.mutate { $0.append(host) }
                return host == "dummy.example.com" ? png : nil
            }
        )
        await model.createVault(password: password, confirmation: password)
        let site = Item(category: .login, title: "Dummy", username: "dummy-user", password: "dummy-pass", urls: ["https://dummy.example.com/login"])
        let missing = Item(category: .login, title: "Missing", username: "dummy-user", password: "dummy-pass", urls: ["https://missing.example.com"])
        let local = Item(category: .login, title: "Router", username: "dummy-user", password: "dummy-pass", urls: ["http://192.168.0.1"])
        model.save(site)
        model.save(missing)
        model.save(local)

        await model.refreshSiteIcons()
        XCTAssertEqual(fetched.value.sorted(), ["dummy.example.com", "missing.example.com"])
        XCTAssertEqual(model.siteIcon(for: site), png)
        XCTAssertNil(model.siteIcon(for: missing))
        XCTAssertNil(model.siteIcon(for: local))

        await model.refreshSiteIcons()
        XCTAssertEqual(fetched.value.count, 2)

        model.lock()
        XCTAssertNil(model.siteIcon(for: site))
        await model.unlock(password: password)
        XCTAssertEqual(model.siteIcon(for: site), png)

        model.siteIconsEnabled = false
        XCTAssertNil(model.siteIcon(for: site))
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.siteIconDirectory.path))
        await model.refreshSiteIcons()
        XCTAssertEqual(fetched.value.count, 2)
    }

    func testShareFileOpensIntoAnotherVault() async throws {
        let sender = await makeUnlockedModel()
        let item = Item(category: .login, title: "Dummy Shop", username: "dummy-user", password: "dummy-shared-pass", urls: ["https://dummy.example.com"])
        sender.save(item)
        let share = try await sender.makeShareFile(for: item.id, days: 7, includeFiles: true)
        XCTAssertNil(share.data.range(of: Data("dummy-shared-pass".utf8)))

        let other = directory.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let model = AppModel(
            store: VaultStore(url: other.appendingPathComponent("vault.pmvault"), revisions: InMemoryRevisionStore()),
            secretKeys: InMemorySecretKeyStore(),
            defaults: defaults,
            iterations: 1000,
            minimumIterations: 1000,
            biometrics: biometrics,
            clipboard: ClipboardManager(pasteboard: pasteboard)
        )
        await model.createVault(password: password, confirmation: password)
        XCTAssertEqual(model.phase, .unlocked)
        do {
            try await model.receiveShare(share.data, passphrase: "dummy-wrong-words")
            XCTFail("違う合言葉で開けた")
        } catch {
            XCTAssertEqual(error as? ItemShareError, .wrongPassphrase)
        }
        let received = try await model.receiveShare(share.data, passphrase: share.passphrase)
        XCTAssertEqual(received?.password, "dummy-shared-pass")
        XCTAssertNotEqual(received?.id, item.id)
        XCTAssertEqual(model.selectedItemID, received?.id)
        XCTAssertEqual(model.contents.activeItems.filter { $0.title == "Dummy Shop" }.count, 1)

        model.lock()
        let locked = try await model.receiveShare(share.data, passphrase: share.passphrase)
        XCTAssertNil(locked)
    }

    func testExportNeedsTheMasterPasswordAgain() async throws {
        let model = await makeUnlockedModel()
        model.save(Item(category: .login, title: "Dummy site", username: "dummy-user", password: "dummy-pass-1", urls: ["https://example.com"]))

        do {
            _ = try await model.exportVault(format: .csv, password: "dummy-wrong-password")
            XCTFail("違うパスワードで書き出せた")
        } catch {
            XCTAssertEqual(error as? VaultError, .wrongPasswordOrSecretKey)
        }

        let result = try await model.exportVault(format: .csv, password: password)
        XCTAssertEqual(result.itemCount, model.contents.items.count)
        XCTAssertTrue(String(decoding: result.data, as: UTF8.self).contains("dummy-pass-1"))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pm-vault-export-\(UUID().uuidString).csv")
        defer { try? FileManager.default.removeItem(at: url) }
        try model.saveExport(result, to: url)
        XCTAssertEqual(try Data(contentsOf: url), result.data)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        XCTAssertTrue(model.exportMessage?.contains(url.lastPathComponent) ?? false)

        model.lock()
        do {
            _ = try await model.exportVault(format: .json, password: password)
            XCTFail("ロック中に書き出せた")
        } catch {}
    }

    func testChangesFromAnotherProcessAreReloaded() async throws {
        let model = await makeUnlockedModel()
        let key = try XCTUnwrap(model.secretKey)
        let other = try VaultSession.unlock(
            store: VaultStore(url: directory.appendingPathComponent("vault.pmvault")),
            password: password, secretKey: key, minimumIterations: 1000
        )
        try other.modify { $0.add(Item(category: .apiCredential, title: "Dummy From CLI")) }
        model.reloadFromDisk()
        XCTAssertEqual(model.contents.items.map(\.title), ["Dummy From CLI"])
    }

    func testChangePasswordRequiresMatchAndWorks() async {
        let model = await makeUnlockedModel()
        let newPassword = "dummy-new-violet-lamp-7"
        let mismatched = await model.changePassword(to: newPassword, confirmation: "dummy-other")
        XCTAssertFalse(mismatched)
        let changed = await model.changePassword(to: newPassword, confirmation: newPassword)
        XCTAssertTrue(changed)
        model.prepareForQuit()
        await model.unlock(password: password)
        XCTAssertEqual(model.phase, .locked)
        await model.unlock(password: newPassword)
        XCTAssertEqual(model.phase, .unlocked)
    }

    func testCopyMarksClipboardConcealedAndClearsOnlyOwnContent() async {
        let model = await makeUnlockedModel()
        defaults.set(0, forKey: SettingsKey.clipboardSeconds)
        model.copy("dummy-secret-value")
        XCTAssertEqual(pasteboard.string(forType: .string), "dummy-secret-value")
        XCTAssertNotNil(pasteboard.data(forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")))
        model.prepareForQuit()
        XCTAssertNil(pasteboard.string(forType: .string))

        model.copy("dummy-secret-value")
        pasteboard.clearContents()
        pasteboard.setString("dummy-user-text", forType: .string)
        model.clipboard.clearNowIfOwned()
        XCTAssertEqual(pasteboard.string(forType: .string), "dummy-user-text")
    }
}

@MainActor
final class AppModelImportTests: XCTestCase {
    func testImportCSVAddsItemsOnce() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-ui-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "pm-ui-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let model = AppModel(
            store: VaultStore(url: directory.appendingPathComponent("vault.pmvault")),
            secretKeys: InMemorySecretKeyStore(),
            defaults: defaults,
            iterations: 1000,
            minimumIterations: 1000,
            biometrics: FakeBiometrics(),
            clipboard: ClipboardManager(pasteboard: NSPasteboard(name: NSPasteboard.Name(suite)))
        )
        await model.createVault(password: "dummy-orange-kettle-42", confirmation: "dummy-orange-kettle-42")
        let csv = directory.appendingPathComponent("export.csv")
        try Data("name,url,username,password\nDummy,https://a.example.com,dummy,dummy-pass-8\n".utf8).write(to: csv)
        model.importCSV(from: csv)
        XCTAssertEqual(model.contents.items.map(\.title), ["Dummy"])
        XCTAssertNotNil(model.importMessage)
        model.importCSV(from: csv)
        XCTAssertEqual(model.contents.items.count, 1)
    }
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
    func mutate(_ body: (inout T) -> Void) {
        lock.lock(); body(&stored); lock.unlock()
    }
}

@MainActor
final class AppModelAgentTests: XCTestCase {
    let password = "dummy-orange-kettle-42"
    var directory: URL!
    var defaults: UserDefaults!
    var biometrics: FakeBiometrics!
    let clock = Box(Date(timeIntervalSince1970: 1_000_000))
    let terminal = Box(TerminalSession(key: "tty:1", name: "zsh"))
    let asks = Box<[SecretAsk]>([])
    let typed = Box<String?>("dummy-typed-token")

    override func setUp() async throws {
        directory = URL(fileURLWithPath: "/tmp/pmui-\(UUID().uuidString.prefix(8))")
        let suite = "pm-ui-agent-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: SettingsKey.cliIntegration)
        biometrics = FakeBiometrics()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func makeModel() async -> AppModel {
        let clock = self.clock
        let terminal = self.terminal
        let model = AppModel(
            store: VaultStore(url: directory.appendingPathComponent("vault.pmvault")),
            secretKeys: InMemorySecretKeyStore(),
            defaults: defaults,
            iterations: 1000,
            minimumIterations: 1000,
            biometrics: biometrics,
            clipboard: ClipboardManager(pasteboard: NSPasteboard(name: NSPasteboard.Name("pm-ui-agent-\(UUID().uuidString)"))),
            terminalSession: { _ in terminal.value },
            now: { clock.value },
            askSecret: { [asks, typed] ask in
                asks.value.append(ask)
                return typed.value
            }
        )
        await model.createVault(password: password, confirmation: password)
        model.save(Item(category: .apiCredential, title: "Tokens", customFields: [CustomField(label: "TOKEN", value: "dummy-token-1")]))
        return model
    }

    func testFoldersFilterSidebarAndMoveItems() async throws {
        let model = await makeModel()
        let tokens = try XCTUnwrap(model.contents.items.first { $0.title == "Tokens" })
        XCTAssertTrue(model.createFolder(named: "Work"))
        XCTAssertFalse(model.createFolder(named: "work"))
        let work = try XCTUnwrap(model.contents.folder(named: "Work"))
        XCTAssertEqual(model.sidebar, .folder(work.id))
        XCTAssertEqual(model.selectedFolderID, work.id)
        XCTAssertTrue(model.visibleItems.isEmpty)

        model.moveItem(tokens.id, toFolder: work.id)
        XCTAssertEqual(model.visibleItems.map(\.title), ["Tokens"])
        model.sidebar = .folder(nil)
        XCTAssertTrue(model.visibleItems.isEmpty)

        XCTAssertTrue(model.renameFolder(work.id, to: "Job"))
        model.deleteFolder(work.id)
        XCTAssertNotNil(model.contents.folder(id: work.id))
        model.moveItem(tokens.id, toFolder: nil)
        model.sidebar = .folder(work.id)
        model.deleteFolder(work.id)
        XCTAssertTrue(model.contents.folders.isEmpty)
        XCTAssertEqual(model.sidebar, .all)
    }

    func testRestoreValueBringsBackOverwrittenToken() async throws {
        let model = await makeModel()
        var tokens = try XCTUnwrap(model.contents.items.first { $0.title == "Tokens" })
        tokens.customFields[0].value = "dummy-token-2"
        model.save(tokens)
        tokens = try XCTUnwrap(model.contents.item(id: tokens.id))
        let entry = try XCTUnwrap(tokens.valueHistory.first)
        XCTAssertEqual(entry.value, "dummy-token-1")

        model.restoreValue(entry, of: tokens.id)
        tokens = try XCTUnwrap(model.contents.item(id: tokens.id))
        XCTAssertEqual(tokens.value(forField: "TOKEN"), "dummy-token-1")
        XCTAssertEqual(tokens.valueHistory.first?.value, "dummy-token-2")

        model.moveToTrash(tokens.id)
        model.restoreValue(entry, of: tokens.id)
        XCTAssertEqual(model.contents.item(id: tokens.id)?.value(forField: "TOKEN"), "dummy-token-1")
    }

    func testDuplicateSelectsTheCopyAndLargeTypeClearsOnLock() async throws {
        let model = await makeModel()
        let tokens = try XCTUnwrap(model.contents.items.first { $0.title == "Tokens" })
        model.setArchived(tokens.id, true)
        model.sidebar = .archive
        model.duplicate(tokens.id)
        let copy = try XCTUnwrap(model.selectedItem)
        XCTAssertEqual(copy.title, "Tokens のコピー")
        XCTAssertEqual(copy.value(forField: "TOKEN"), "dummy-token-1")
        XCTAssertEqual(model.sidebar, .all)
        XCTAssertTrue(model.visibleItems.contains { $0.id == copy.id })

        model.showLargeType("TOKEN", "")
        XCTAssertNil(model.largeType)
        model.showLargeType("TOKEN", "dummy-token-1")
        XCTAssertEqual(model.largeType?.value, "dummy-token-1")
        model.lock()
        XCTAssertNil(model.largeType)
        model.showLargeType("TOKEN", "dummy-token-1")
        XCTAssertNil(model.largeType)
    }

    func testConflictCopiesAreMergedWhenTheAppComesBack() async throws {
        let model = await makeModel()
        let key = try XCTUnwrap(model.secretKey)
        let base = try Data(contentsOf: model.store.url)
        model.save(Item(category: .password, title: "Dummy Here", password: "dummy-here"))
        let copyURL = directory.appendingPathComponent("vault 2.pmvault")
        try base.write(to: copyURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copyURL.path)
        let other = try VaultSession.unlock(store: VaultStore(url: copyURL), password: password, secretKey: key, minimumIterations: 1000)
        try other.modify { $0.add(Item(category: .password, title: "Dummy There", password: "dummy-there")) }

        model.reloadFromDisk()
        XCTAssertEqual(Set(model.contents.items.map(\.title)), ["Tokens", "Dummy Here", "Dummy There"])
        XCTAssertNotNil(model.syncMessage)
        XCTAssertTrue(model.store.conflictCopies().isEmpty)
    }

    func relocatableModel(in folder: URL, keys: InMemorySecretKeyStore) -> AppModel {
        AppModel(
            store: VaultStore(
                url: folder.appendingPathComponent(VaultStore.fileName),
                supportDirectory: folder,
                locationFile: folder.appendingPathComponent(VaultLocation.fileName)
            ),
            secretKeys: keys,
            defaults: defaults,
            iterations: 1000,
            minimumIterations: 1000,
            biometrics: biometrics,
            clipboard: ClipboardManager(pasteboard: NSPasteboard(name: NSPasteboard.Name("pm-ui-move-\(UUID().uuidString)")))
        )
    }

    func testMovedVaultStaysOpenAndAnotherMacCanUseIt() async throws {
        let model = relocatableModel(in: directory.appendingPathComponent("here"), keys: InMemorySecretKeyStore())
        await model.createVault(password: password, confirmation: password)
        model.emergencyKit = nil
        let key = try XCTUnwrap(model.secretKey)
        XCTAssertTrue(model.canRelocateVault)
        XCTAssertTrue(model.vaultIsAtDefaultLocation)

        let cloud = directory.appendingPathComponent("cloud", isDirectory: true)
        model.moveVault(to: cloud)
        XCTAssertNil(model.errorMessage)
        let moved = cloud.appendingPathComponent(VaultStore.fileName)
        XCTAssertEqual(model.vaultPath, moved.path)
        XCTAssertFalse(model.vaultIsAtDefaultLocation)
        XCTAssertNotNil(model.syncMessage)
        XCTAssertEqual(model.phase, .unlocked)
        model.save(Item(category: .password, title: "Dummy After", password: "dummy-after"))
        let reopened = try VaultSession.unlock(store: VaultStore(url: moved), password: password, secretKey: key, minimumIterations: 1000)
        XCTAssertEqual(reopened.contents.items.map(\.title), ["Dummy After"])

        let other = relocatableModel(in: directory.appendingPathComponent("other"), keys: InMemorySecretKeyStore())
        XCTAssertEqual(other.phase, .setup)
        other.useVault(at: directory.appendingPathComponent("nothing.pmvault"))
        XCTAssertEqual(other.phase, .setup)
        XCTAssertNotNil(other.errorMessage)
        other.useVault(at: moved)
        XCTAssertNil(other.errorMessage)
        XCTAssertEqual(other.phase, .locked)
        XCTAssertTrue(other.needsSecretKey)
        await other.unlock(password: password, secretKeyText: key.formatted)
        XCTAssertEqual(other.phase, .unlocked)
        XCTAssertEqual(other.contents.items.map(\.title), ["Dummy After"])
    }

    func testOpenRelatedItemSwitchesSidebarWhenHidden() async throws {
        let model = await makeModel()
        let tokens = try XCTUnwrap(model.contents.items.first { $0.title == "Tokens" })
        model.save(Item(category: .server, title: "Dummy Server"))
        let server = try XCTUnwrap(model.contents.items.first { $0.title == "Dummy Server" })
        model.link(server.id, tokens.id)
        XCTAssertEqual(model.contents.relatedItems(of: tokens.id).map(\.id), [server.id])

        model.setArchived(tokens.id, true)
        model.sidebar = .category(.server)
        model.open(tokens.id)
        XCTAssertEqual(model.sidebar, .archive)
        XCTAssertEqual(model.selectedItemID, tokens.id)
        model.open(server.id)
        XCTAssertEqual(model.sidebar, .all)

        model.unlink(tokens.id, server.id)
        XCTAssertTrue(model.contents.relatedItems(of: server.id).isEmpty)
    }

    func testTrashRestoresAndPurgesAfterThirtyDays() async throws {
        let model = await makeModel()
        let tokens = try XCTUnwrap(model.contents.items.first { $0.title == "Tokens" })
        model.moveToTrash(tokens.id)
        XCTAssertTrue(model.contents.activeItems.isEmpty)
        model.sidebar = .trash
        XCTAssertEqual(model.visibleItems.map(\.title), ["Tokens"])

        model.restoreFromTrash(tokens.id)
        model.sidebar = .all
        XCTAssertEqual(model.visibleItems.map(\.title), ["Tokens"])

        model.save(Item(category: .secureNote, title: "Dummy Note"))
        let note = try XCTUnwrap(model.contents.items.first { $0.title == "Dummy Note" })
        model.moveToTrash(note.id)
        model.emptyTrash()
        XCTAssertNil(model.contents.item(id: note.id))

        model.moveToTrash(tokens.id)
        clock.value = clock.value.addingTimeInterval(31 * 24 * 60 * 60)
        model.lock()
        await model.unlock(password: password)
        XCTAssertEqual(model.phase, .unlocked)
        XCTAssertNil(model.contents.item(id: tokens.id))
    }

    let request = AgentRequest(references: ["pm://Tokens/TOKEN", "pm://Tokens/none"], command: "pm run node")
    let peer = AgentPeer(uid: getuid(), pid: getpid())

    func testAsksOncePerTerminal() async {
        let model = await makeModel()
        let first = await model.handleAgentRequest(request, from: peer)
        XCTAssertEqual(first, AgentResponse(status: .ok, values: ["dummy-token-1", nil]))
        XCTAssertEqual(biometrics.prompts, 1)
        _ = await model.handleAgentRequest(request, from: peer)
        XCTAssertEqual(biometrics.prompts, 1)
        XCTAssertEqual(model.agentGrants["tty:1"]?.session.name, "zsh")

        terminal.value = TerminalSession(key: "tty:2", name: "bash")
        _ = await model.handleAgentRequest(request, from: peer)
        XCTAssertEqual(biometrics.prompts, 2)
        XCTAssertEqual(model.agentGrants.count, 2)
    }

    func testStatusAnswersWithoutAskingOrLogging() async {
        let model = await makeModel()
        var status = AgentRequest(kind: .status, command: "Claude Code から pm doctor")
        status.agent = "Claude Code"
        let before = await model.handleAgentRequest(status, from: peer)
        XCTAssertEqual(before, AgentResponse(status: .ok, message: AppModel.notGrantedStatus))
        XCTAssertEqual(biometrics.prompts, 0)
        XCTAssertTrue(model.agentActivity.entries.isEmpty)

        var tokens = AgentRequest(references: ["pm://Tokens/TOKEN"], command: "Claude Code から pm run npm test")
        tokens.agent = "Claude Code"
        _ = await model.handleAgentRequest(tokens, from: peer)
        let after = await model.handleAgentRequest(status, from: peer)
        XCTAssertEqual(after.message, AppModel.grantedStatus)
        XCTAssertEqual(biometrics.prompts, 1)
        XCTAssertNil(after.values)

        model.lock()
        let locked = await model.handleAgentRequest(status, from: peer)
        XCTAssertEqual(locked.status, .locked)
    }

    func testAgentGrantsCoverOnlyTheItemsAlreadyApproved() async throws {
        let model = await makeModel()
        model.save(Item(category: .apiCredential, title: "Other", customFields: [CustomField(label: "TOKEN", value: "dummy-other-1")]))
        var tokens = AgentRequest(references: ["pm://Tokens/TOKEN"], command: "Claude Code から pm run npm test")
        tokens.agent = "Claude Code"
        var other = AgentRequest(references: ["pm://Other/TOKEN", "pm://Tokens/TOKEN"], command: "Claude Code から pm run deploy")
        other.agent = "Claude Code"

        let first = await model.handleAgentRequest(tokens, from: peer)
        XCTAssertEqual(first.values, ["dummy-token-1"])
        XCTAssertEqual(biometrics.prompts, 1)
        _ = await model.handleAgentRequest(tokens, from: peer)
        XCTAssertEqual(biometrics.prompts, 1)
        let key = "tty:1" + AppModel.agentGrantSuffix
        let grant = try XCTUnwrap(model.agentGrants[key])
        XCTAssertEqual(grant.session.name, "zsh（Claude Code）")
        XCTAssertEqual(model.agentGrantItemTitles(grant), ["Tokens"])

        biometrics.succeeds = false
        let refused = await model.handleAgentRequest(other, from: peer)
        XCTAssertEqual(refused.status, .denied)
        XCTAssertTrue(refused.message?.contains("「Other」") ?? false, refused.message ?? "")
        XCTAssertNil(refused.values)
        XCTAssertEqual(biometrics.prompts, 2)
        let stillAllowed = await model.handleAgentRequest(tokens, from: peer)
        XCTAssertEqual(stillAllowed.values, ["dummy-token-1"])
        XCTAssertEqual(biometrics.prompts, 2)

        biometrics.succeeds = true
        let approved = await model.handleAgentRequest(other, from: peer)
        XCTAssertEqual(approved.values, ["dummy-other-1", "dummy-token-1"])
        XCTAssertEqual(biometrics.prompts, 3)
        _ = await model.handleAgentRequest(other, from: peer)
        XCTAssertEqual(biometrics.prompts, 3)
        XCTAssertEqual(model.agentGrants[key].flatMap(model.agentGrantItemTitles), ["Other", "Tokens"])

        var listing = AgentRequest(kind: .metadata, command: "Claude Code から pm ls")
        listing.agent = "Claude Code"
        terminal.value = TerminalSession(key: "tty:2", name: "bash")
        _ = await model.handleAgentRequest(listing, from: peer)
        XCTAssertEqual(biometrics.prompts, 4)
        XCTAssertEqual(model.agentGrants["tty:2" + AppModel.agentGrantSuffix].flatMap(model.agentGrantItemTitles), [])
        _ = await model.handleAgentRequest(tokens, from: peer)
        XCTAssertEqual(biometrics.prompts, 5)

        let plain = await model.handleAgentRequest(request, from: peer)
        XCTAssertEqual(plain.values, ["dummy-token-1", nil])
        XCTAssertEqual(biometrics.prompts, 6)
        XCTAssertNil(model.agentGrants["tty:2"]?.items)
        XCTAssertEqual(model.agentActivity.entries.first?.requester, "bash")
        XCTAssertEqual(model.agentActivity.entries.dropFirst().first?.requester, "bash（Claude Code）")
    }

    func testAgentsStoreAndAskForValues() async throws {
        let model = await makeModel()
        let store = AgentRequest(kind: .store, command: "Claude Code から pm set", references: ["pm://Stripe/STRIPE_KEY"], value: "dummy-stripe-1")
        let created = await model.handleAgentRequest(store, from: peer)
        XCTAssertEqual(created.status, .ok, created.message ?? "")
        XCTAssertEqual(created.values, ["pm://Stripe/STRIPE_KEY"])
        XCTAssertEqual(biometrics.prompts, 1)
        let stripe = try XCTUnwrap(model.contents.items.first { $0.title == "Stripe" })
        XCTAssertEqual(stripe.value(forField: "STRIPE_KEY"), "dummy-stripe-1")

        var overwrite = store
        overwrite.value = "dummy-stripe-2"
        biometrics.succeeds = false
        let refused = await model.handleAgentRequest(overwrite, from: peer)
        XCTAssertEqual(refused.status, .denied)
        XCTAssertEqual(biometrics.prompts, 2)
        biometrics.succeeds = true
        let replaced = await model.handleAgentRequest(overwrite, from: peer)
        XCTAssertEqual(replaced.status, .ok)
        XCTAssertEqual(model.contents.items.first { $0.title == "Stripe" }?.value(forField: "STRIPE_KEY"), "dummy-stripe-2")

        let ask = AgentRequest(kind: .ask, command: "Claude Code から pm ask", name: "dummy reason", references: ["pm://OpenAI/OPENAI_API_KEY"])
        let answered = await model.handleAgentRequest(ask, from: peer)
        XCTAssertEqual(answered.values, ["pm://OpenAI/OPENAI_API_KEY"])
        XCTAssertNil(answered.message?.range(of: "dummy-typed-token"))
        XCTAssertEqual(asks.value.last?.requester, "zsh")
        XCTAssertEqual(asks.value.last?.note, "dummy reason")
        XCTAssertEqual(asks.value.last?.replacing, false)
        XCTAssertEqual(model.contents.items.first { $0.title == "OpenAI" }?.value(forField: "OPENAI_API_KEY"), "dummy-typed-token")

        typed.value = nil
        let declined = await model.handleAgentRequest(ask, from: peer)
        XCTAssertEqual(declined.status, .denied)
        XCTAssertEqual(asks.value.last?.replacing, true)
    }

    func testAgentRequestsAreLoggedWithoutValues() async throws {
        let model = await makeModel()
        let resolve = AgentRequest(references: ["pm://Tokens/TOKEN"], command: "Claude Code から pm run npm test")
        let answered = await model.handleAgentRequest(resolve, from: peer)
        XCTAssertEqual(answered.values, ["dummy-token-1"])
        let store = AgentRequest(kind: .store, command: "Claude Code から pm set", references: ["pm://Tokens/TOKEN"], value: "dummy-token-9")
        biometrics.succeeds = false
        let refused = await model.handleAgentRequest(store, from: peer)
        XCTAssertEqual(refused.status, .denied)

        let entries = model.agentActivity.entries
        XCTAssertEqual(entries.map(\.kind), ["値を保存", "値を渡す"])
        XCTAssertEqual(entries.map(\.outcome), [.denied, .allowed])
        XCTAssertEqual(entries.last?.targets, ["pm://Tokens/TOKEN"])
        XCTAssertEqual(entries.last?.requester, "zsh")
        XCTAssertEqual(entries.last?.command, "Claude Code から pm run npm test")

        let file = directory.appendingPathComponent(AgentActivityStore.fileName)
        let raw = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        XCTAssertFalse(raw.contains("Claude"))
        XCTAssertFalse(raw.contains("dummy-token"))

        model.lock()
        XCTAssertTrue(model.agentActivity.entries.isEmpty)
        let locked = await model.handleAgentRequest(resolve, from: peer)
        XCTAssertEqual(locked.status, .locked)
    }

    func testBrowserSavesLoginsIntoTheVault() async throws {
        let model = await makeModel()
        let save = AgentRequest(
            kind: .save, command: "Chrome 拡張", url: "https://example.com/signup",
            credentials: AgentCredentials(username: "dummy-user", password: "dummy-pass-1", oneTimeCode: nil)
        )
        let created = await model.handleAgentRequest(save, from: peer)
        XCTAssertEqual(created.status, .ok, created.message ?? "")
        XCTAssertEqual(biometrics.prompts, 1)
        let item = try XCTUnwrap(model.contents.items.first { $0.title == "example.com" })
        XCTAssertEqual(item.password, "dummy-pass-1")
        XCTAssertEqual(item.urls, ["https://example.com"])

        model.reloadFromDisk()
        XCTAssertEqual(model.contents.item(id: item.id)?.password, "dummy-pass-1")

        let revision = model.contents.revision
        let same = await model.handleAgentRequest(save, from: peer)
        XCTAssertEqual(same.status, .ok)
        XCTAssertEqual(model.contents.revision, revision)

        var bad = save
        bad.credentials?.password = ""
        let rejected = await model.handleAgentRequest(bad, from: peer)
        XCTAssertEqual(rejected.status, .error)
        XCTAssertEqual(model.contents.revision, revision)
        XCTAssertNil(model.errorMessage)
    }

    func testCardFillAsksEveryTime() async throws {
        let model = await makeModel()
        var card = Item(category: .creditCard, title: "Dummy card", customFields: ItemTemplate.customFields(for: .creditCard))
        card.customFields[1].value = "4242 4242 4242 4242"
        model.save(card)
        var address = Item(category: .identity, title: "Dummy home", customFields: ItemTemplate.customFields(for: .identity))
        address.customFields[0].value = "dummy-family"
        model.save(address)

        let fillAddress = AgentRequest(kind: .fillForm, command: "Chrome 拡張", url: "https://shop.example.com/checkout", itemID: address.id.uuidString)
        let first = await model.handleAgentRequest(fillAddress, from: peer)
        XCTAssertEqual(first.fields?["family-name"], "dummy-family")
        XCTAssertEqual(biometrics.prompts, 1)
        _ = await model.handleAgentRequest(fillAddress, from: peer)
        XCTAssertEqual(biometrics.prompts, 1)

        let fillCard = AgentRequest(kind: .fillForm, command: "Chrome 拡張", url: "https://shop.example.com/checkout", itemID: card.id.uuidString)
        let filled = await model.handleAgentRequest(fillCard, from: peer)
        XCTAssertEqual(filled.fields?["cc-number"], "4242424242424242")
        XCTAssertEqual(biometrics.prompts, 2)
        _ = await model.handleAgentRequest(fillCard, from: peer)
        XCTAssertEqual(biometrics.prompts, 3)

        biometrics.succeeds = false
        let denied = await model.handleAgentRequest(fillCard, from: peer)
        XCTAssertEqual(denied.status, .denied)
        XCTAssertNil(denied.fields)
    }

    func testPasskeysAskEveryTimeAndSaveToVault() async throws {
        let model = await makeModel()
        let challenge = Base64URL.encode(Data("dummy-challenge-0123456789".utf8))
        let create = AgentRequest(kind: .passkeyCreate, command: "Chrome 拡張", url: "https://example.com/signup", passkey: PasskeyRequest(
            rpName: "Example",
            userID: Base64URL.encode(Data("dummy-user".utf8)),
            userName: "dummy@example.com",
            challenge: challenge,
            algorithms: [-7]
        ))
        let created = await model.handleAgentRequest(create, from: peer)
        XCTAssertEqual(created.status, .ok)
        XCTAssertEqual(biometrics.prompts, 2)
        XCTAssertEqual(model.contents.items.compactMap(\.passkey).first?.rpID, "example.com")

        let get = PasskeyRequest(challenge: challenge)
        let list = await model.handleAgentRequest(AgentRequest(kind: .passkeyList, command: "Chrome 拡張", url: "https://example.com/login", passkey: get), from: peer)
        XCTAssertEqual(list.passkeys?.count, 1)
        XCTAssertEqual(biometrics.prompts, 2)
        let itemID = try XCTUnwrap(list.passkeys?.first?.itemID)
        let signed = await model.handleAgentRequest(AgentRequest(kind: .passkeyGet, command: "Chrome 拡張", url: "https://example.com/login", itemID: itemID, passkey: get), from: peer)
        XCTAssertNotNil(signed.passkeyCredential?.signature)
        XCTAssertEqual(biometrics.prompts, 3)

        biometrics.succeeds = false
        let denied = await model.handleAgentRequest(AgentRequest(kind: .passkeyGet, command: "Chrome 拡張", url: "https://example.com/login", itemID: itemID, passkey: get), from: peer)
        XCTAssertEqual(denied.status, .denied)
        XCTAssertNil(denied.passkeyCredential)
    }

    func testDeniedWithoutApproval() async {
        let model = await makeModel()
        biometrics.succeeds = false
        let response = await model.handleAgentRequest(request, from: peer)
        XCTAssertEqual(response.status, .denied)
        XCTAssertNil(response.values)
        XCTAssertTrue(model.agentGrants.isEmpty)
    }

    func testGrantExpiresAndLockClearsIt() async {
        let model = await makeModel()
        _ = await model.handleAgentRequest(request, from: peer)
        clock.value = clock.value.addingTimeInterval(9 * 60)
        _ = await model.handleAgentRequest(request, from: peer)
        XCTAssertEqual(biometrics.prompts, 1)
        clock.value = clock.value.addingTimeInterval(11 * 60)
        _ = await model.handleAgentRequest(request, from: peer)
        XCTAssertEqual(biometrics.prompts, 2)

        model.lock()
        XCTAssertTrue(model.agentGrants.isEmpty)
        let locked = await model.handleAgentRequest(request, from: peer)
        XCTAssertEqual(locked.status, .locked)
        XCTAssertEqual(biometrics.prompts, 2)
    }

    func testGrantEndsAfterMaxAge() async {
        let model = await makeModel()
        for _ in 0..<85 {
            _ = await model.handleAgentRequest(request, from: peer)
            clock.value = clock.value.addingTimeInterval(9 * 60)
        }
        XCTAssertEqual(biometrics.prompts, 2)
    }

    func testDisabledSettingAnswersLocked() async {
        let model = await makeModel()
        defaults.set(false, forKey: SettingsKey.cliIntegration)
        let response = await model.handleAgentRequest(request, from: peer)
        XCTAssertEqual(response.status, .locked)
        XCTAssertEqual(biometrics.prompts, 0)
    }

    func testServesOverSocket() async throws {
        let model = await makeModel()
        model.updateAgentServer()
        XCTAssertTrue(model.agentRunning, model.agentProblem ?? "")
        let path = AgentSocket.defaultPath(for: VaultStore(url: directory.appendingPathComponent("vault.pmvault")))
        let request = self.request
        let response = try await Task.detached {
            try AgentClient(path: path, timeoutSeconds: 10).send(request)
        }.value
        XCTAssertEqual(response, AgentResponse(status: .ok, values: ["dummy-token-1", nil]))

        defaults.set(false, forKey: SettingsKey.cliIntegration)
        model.updateAgentServer()
        XCTAssertFalse(model.agentRunning)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func sshModel() async -> (AppModel, SSHKey) {
        defaults.set(true, forKey: SettingsKey.sshAgent)
        let model = await makeModel()
        let key = SSHKey(comment: "dummy@test")
        model.save(Item(category: .sshKey, title: "Dummy server", password: key.openSSHPrivateKey))
        model.save(Item(category: .sshKey, title: "Broken", password: "dummy-not-a-key"))
        return (model, key)
    }

    func signRequest(_ key: SSHKey, _ data: Data) -> SSHAgentRequest {
        .sign(keyBlob: key.publicKeyBlob, data: data, flags: 0)
    }

    func testSSHAgentListsKeysAndAsksOncePerTerminal() async throws {
        let (model, key) = await sshModel()
        defer { model.prepareForQuit() }
        let answer1 = await model.handleSSHAgentRequest(.requestIdentities, from: peer)
        XCTAssertEqual(answer1, SSHAgentProtocol.identities([key]))
        XCTAssertEqual(biometrics.prompts, 0)

        let data = Data("dummy challenge".utf8)
        let reply = await model.handleSSHAgentRequest(signRequest(key, data), from: peer)
        XCTAssertEqual(reply.first, 14)
        XCTAssertEqual(biometrics.prompts, 1)
        XCTAssertEqual(model.sshAgentGrants.map(\.session.name), ["zsh（SSH）"])
        XCTAssertTrue(model.cliAgentGrants.isEmpty)
        _ = await model.handleSSHAgentRequest(signRequest(key, data), from: peer)
        XCTAssertEqual(biometrics.prompts, 1)

        _ = await model.handleAgentRequest(request, from: peer)
        XCTAssertEqual(biometrics.prompts, 2)
        model.revokeAgentGrants()
        XCTAssertEqual(model.sshAgentGrants.count, 1)
        model.revokeSSHAgentGrants()
        XCTAssertTrue(model.agentGrants.isEmpty)
    }

    func testSSHAgentRefusesWithoutApprovalOrWhenLocked() async {
        let (model, key) = await sshModel()
        defer { model.prepareForQuit() }
        let data = Data("dummy challenge".utf8)
        biometrics.succeeds = false
        let answer2 = await model.handleSSHAgentRequest(signRequest(key, data), from: peer)
        XCTAssertEqual(answer2, Data([5]))
        let answer3 = await model.handleSSHAgentRequest(signRequest(SSHKey(), data), from: peer)
        XCTAssertEqual(answer3, Data([5]))
        XCTAssertEqual(biometrics.prompts, 1)

        biometrics.succeeds = true
        model.lock()
        let answer4 = await model.handleSSHAgentRequest(.requestIdentities, from: peer)
        XCTAssertEqual(answer4, SSHAgentProtocol.identities([]))
        let answer5 = await model.handleSSHAgentRequest(signRequest(key, data), from: peer)
        XCTAssertEqual(answer5, Data([5]))
        XCTAssertEqual(biometrics.prompts, 1)
    }

    func testSSHAgentServesOpenSSHOverSocket() async throws {
        let (model, key) = await sshModel()
        defer { model.prepareForQuit() }
        XCTAssertTrue(model.sshAgentRunning, model.sshAgentProblem ?? "")
        let path = model.sshAgentPath
        XCTAssertEqual(path, directory.appendingPathComponent("ssh-agent.sock").path)
        let listed = try await Task.detached { () -> String in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-add")
            process.arguments = ["-L"]
            process.environment = ["SSH_AUTH_SOCK": path]
            let output = Pipe()
            process.standardOutput = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }.value
        XCTAssertEqual(listed.trimmingCharacters(in: .whitespacesAndNewlines), key.authorizedKey)

        defaults.set(false, forKey: SettingsKey.sshAgent)
        model.updateSSHAgentServer()
        XCTAssertFalse(model.sshAgentRunning)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }
}

final class AutoTypeTests: XCTestCase {
    func testStepsTypeUsernameTabPassword() {
        XCTAssertEqual(
            AutoType.steps(for: Item(category: .login, title: "Dummy", username: "dummy", password: "dummy-pass-9")),
            [.text("dummy"), .tab, .text("dummy-pass-9")]
        )
        XCTAssertEqual(AutoType.steps(for: Item(category: .password, title: "Dummy", password: "dummy-pass-9")), [.text("dummy-pass-9")])
        XCTAssertEqual(AutoType.steps(for: Item(category: .login, title: "Dummy", username: "dummy")), [.text("dummy")])
        XCTAssertEqual(AutoType.steps(for: Item(category: .secureNote, title: "Dummy")), [])
        XCTAssertEqual(AutoType.steps(for: Item(category: .sshKey, title: "Dummy", password: SSHKey().openSSHPrivateKey)), [])
    }
}

final class FakeTwoFactorFetcher: @unchecked Sendable {
    let data: Data
    var calls = 0
    var failing = false

    init(_ data: Data) {
        self.data = data
    }

    func fetch() throws -> Data {
        calls += 1
        if failing { throw URLError(.notConnectedToInternet) }
        return data
    }
}

final class NotesTextTests: XCTestCase {
    func testMarkdownKeepsLineBreaksAndOnlyWebLinks() {
        let text = NotesText.attributed("**dummy** note\n[site](https://example.com) [run](file:///etc/hosts)")
        XCTAssertEqual(String(text.characters), "dummy note\nsite run")
        let links = text.runs.compactMap(\.link)
        XCTAssertEqual(links, [URL(string: "https://example.com")!])
        XCTAssertEqual(String(NotesText.attributed("dummy [unclosed").characters), "dummy [unclosed")
    }
}
