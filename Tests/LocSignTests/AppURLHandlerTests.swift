import XCTest
import ZIPFoundation
import UniformTypeIdentifiers
@testable import LocSign

@MainActor
final class AppURLHandlerTests: XCTestCase {
    func testFreshLaunchImportsRealIPAAndRestoresRememberedSigningIdentity() async throws {
        let f = try fixture()
        let ipa = try f.ipa(name: "示例 应用.IPA")
        try f.settings.saveSigningChoice(.init(personal: true, identifier: "com.personal.saved"),
                                         bundleID: "org.example.demo", teamID: "TEAM")
        let signing = SigningViewModel(settings: f.settings)
        var team = ""
        let router = AppURLHandler(signing: signing, teamID: { team }, prepare: { team = "TEAM" })
        router.selectedTab = .settings
        let previousNavigation = router.navigationID
        await router.open(ipa)
        XCTAssertEqual(router.selectedTab, .signing)
        XCTAssertNotEqual(router.navigationID, previousNavigation)
        XCTAssertEqual(signing.ipaName, "示例 应用.IPA")
        XCTAssertEqual(signing.ipaPreview?.name, "Demo")
        XCTAssertEqual(signing.ipaPreview?.version, "1.2")
        XCTAssertNil(signing.ipaPreviewError)
        XCTAssertNil(signing.ipaPreview?.automaticSigningIssue)
        XCTAssertTrue(signing.usesPersonalBundleID)
        XCTAssertEqual(signing.personalBundleID, "com.personal.saved")
        XCTAssertFalse(signing.isInstalling)
        XCTAssertNil(signing.outputURL)
        XCTAssertNil(router.message)
        XCTAssertNil(f.settings.operationID)
        XCTAssertFalse(router.isOpening)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ipa.path))
    }

    func testUnreadableReplacementKeepsPreviousIPAAndReportsFailure() async throws {
        let f = try fixture()
        let signing = SigningViewModel(settings: f.settings)
        let source = try f.ipa()
        _ = await signing.importFile(source, as: .ipa)
        let previous = signing.ipaPreview
        let router = AppURLHandler(signing: signing, teamID: { "" })
        await router.open(f.root.appendingPathComponent("missing.ipa"))
        XCTAssertEqual(signing.ipaPreview, previous)
        XCTAssertEqual(signing.ipaName, "demo.ipa")
        XCTAssertNotNil(router.message)
        XCTAssertFalse(router.isOpening)
        XCTAssertNil(f.settings.operationID)
    }

    func testUnsupportedFileIsReportedWithoutReplacingSelectionOrNavigating() async throws {
        let f = try fixture()
        let signing = SigningViewModel(settings: f.settings)
        _ = await signing.importFile(try f.ipa(), as: .ipa)
        let router = AppURLHandler(signing: signing, teamID: { "" }, callback: { _ in XCTFail("File sent to shortcut handler") })
        router.selectedTab = .location
        await router.open(f.root.appendingPathComponent("certificate.p12"))
        XCTAssertNotNil(router.message)
        XCTAssertEqual(signing.ipaName, "demo.ipa")
        XCTAssertEqual(router.selectedTab, .location)
    }

    func testBusyDeviceOperationRejectsExternalIPAWithoutReleasingAnotherLock() async throws {
        let f = try fixture()
        let signing = SigningViewModel(settings: f.settings)
        let router = AppURLHandler(signing: signing, teamID: { "" })
        let token = try XCTUnwrap(f.settings.beginOperation())
        defer { f.settings.endOperation(token) }
        await router.open(try f.ipa())
        XCTAssertNotNil(router.message)
        XCTAssertNil(signing.ipaPreview)
        XCTAssertEqual(f.settings.operationID, token)
    }

    func testAccountBecomingBusyDuringPreparationIsCheckedAgain() async throws {
        let f = try fixture()
        let signing = SigningViewModel(settings: f.settings)
        var blocked = false
        let router = AppURLHandler(signing: signing, teamID: { "" }, prepare: { blocked = true }, blocked: { blocked })
        await router.open(try f.ipa())
        XCTAssertNotNil(router.message)
        XCTAssertNil(signing.ipaPreview)
        XCTAssertFalse(router.isOpening)
    }

    func testStartupAccountRestoreCanFinishBeforeBusyCheckAndImport() async throws {
        let f = try fixture()
        let signing = SigningViewModel(settings: f.settings)
        var restoring = true
        let router = AppURLHandler(signing: signing, teamID: { "" }, prepare: {
            await Task.yield()
            restoring = false
        }, blocked: { restoring })
        await router.open(try f.ipa())
        XCTAssertNotNil(signing.ipaPreview)
        XCTAssertNil(router.message)
    }

    func testRepeatedOpenWhilePreparingKeepsFirstRequestAndReportsBusy() async throws {
        let f = try fixture()
        let first = try f.ipa()
        let second = try f.ipa(name: "second.ipa")
        let signing = SigningViewModel(settings: f.settings)
        let entered = expectation(description: "preparing")
        var resume: CheckedContinuation<Void, Never>?
        let router = AppURLHandler(signing: signing, teamID: { "" }, prepare: {
            await withCheckedContinuation { resume = $0; entered.fulfill() }
        })
        let work = Task { await router.open(first) }
        await fulfillment(of: [entered], timeout: 3)
        // A failed entry assertion must not leave the test waiting forever.
        guard let continuation = resume else { work.cancel(); return }
        XCTAssertTrue(router.isOpening)
        await router.open(second)
        XCTAssertNotNil(router.message)
        continuation.resume()
        await work.value
        XCTAssertEqual(signing.ipaName, "demo.ipa")
        XCTAssertNotNil(router.message, "The first import must not erase the second request's warning")
        XCTAssertFalse(router.isOpening)
    }

    func testCancelExternalImportDrainsWorkerAndRetainsOldPreview() async throws {
        let f = try fixture()
        let first = try f.ipa()
        let next = f.root.appendingPathComponent("next.ipa")
        try Data("delayed".utf8).write(to: next)
        let gate = ExternalImportGate()
        let signing = SigningViewModel(settings: f.settings, inspectPreview: { url in
            if try Data(contentsOf: url) == Data("delayed".utf8) {
                gate.entered.fulfill()
                _ = gate.release.wait(timeout: .now() + 10)
                throw CancellationError()
            }
            return try IPAImportPreviewInspector().inspect(url)
        })
        _ = await signing.importFile(first, as: .ipa)
        let oldPreview = signing.ipaPreview
        let router = AppURLHandler(signing: signing, teamID: { "" })
        let work = Task { await router.open(next) }
        defer { gate.release.signal() }
        await fulfillment(of: [gate.entered], timeout: 3)
        signing.cancelImport()
        XCTAssertNotNil(f.settings.operationID)
        gate.release.signal()
        await work.value
        XCTAssertEqual(signing.ipaPreview, oldPreview)
        XCTAssertEqual(signing.ipaName, "demo.ipa")
        XCTAssertFalse(router.isOpening)
        XCTAssertNil(f.settings.operationID)
    }

    func testShortcutCallbackCompletesExistingLocationRequestWithoutChangingTab() async throws {
        let f = try fixture()
        let launched = expectation(description: "shortcut launched")
        var request: URL?
        let runner = LocationShortcutRunner(openURL: { request = $0; launched.fulfill(); return true })
        let router = AppURLHandler(signing: SigningViewModel(settings: f.settings), teamID: { "" },
                                   blocked: { true }, callback: { runner.handle($0) })
        router.selectedTab = .location
        let navigation = router.navigationID
        let token = try XCTUnwrap(f.settings.beginOperation())
        defer { f.settings.endOperation(token) }
        let work = Task { try await runner.run(.disable) }
        await fulfillment(of: [launched], timeout: 3)
        let query = try XCTUnwrap(URLComponents(url: XCTUnwrap(request), resolvingAgainstBaseURL: false)?.queryItems)
        let callback = try XCTUnwrap(URL(string: XCTUnwrap(query.first(where: { $0.name == "x-success" })?.value)))
        await router.open(callback)
        // Clean up even when the routing implementation has not forwarded it.
        let stillPending = runner.handle(callback)
        XCTAssertFalse(stillPending, "Router must forward the callback")
        try await work.value
        XCTAssertEqual(router.selectedTab, .location)
        XCTAssertEqual(router.navigationID, navigation)
        XCTAssertEqual(f.settings.operationID, token)
        XCTAssertNil(router.message)
    }

    func testDirectoryWithIPAExtensionIsRejectedBeforeReplacingSelection() async throws {
        let f = try fixture()
        let signing = SigningViewModel(settings: f.settings)
        _ = await signing.importFile(try f.ipa(), as: .ipa)
        let directory = f.root.appendingPathComponent("folder.ipa")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let router = AppURLHandler(signing: signing, teamID: { "" })
        await router.open(directory)
        XCTAssertEqual(signing.ipaName, "demo.ipa")
        XCTAssertNotNil(router.message)
    }

    func testBuiltAppRegistersIPADocumentAndKeepsShortcutScheme() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let types = try XCTUnwrap(info["CFBundleDocumentTypes"] as? [[String: Any]])
        let accepted = types.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
        XCTAssertTrue(accepted.contains("com.apple.itunes.ipa"))
        let imported = try XCTUnwrap(info["UTImportedTypeDeclarations"] as? [[String: Any]])
        let ipaType = try XCTUnwrap(imported.first { $0["UTTypeIdentifier"] as? String == "com.apple.itunes.ipa" })
        let tags = try XCTUnwrap(ipaType["UTTypeTagSpecification"] as? [String: Any])
        XCTAssertEqual(tags["public.filename-extension"] as? [String], ["ipa"])
        let resolved = try XCTUnwrap(UTType(filenameExtension: "ipa"))
        XCTAssertTrue(resolved.conforms(to: .data), "IPA must resolve as a file type in the running app")
        let urlTypes = try XCTUnwrap(info["CFBundleURLTypes"] as? [[String: Any]])
        XCTAssertTrue(urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }.contains("locsign"))
    }

    private func fixture() throws -> ExternalImportFixture {
        let f = try ExternalImportFixture()
        addTeardownBlock {
            f.defaults.removePersistentDomain(forName: f.suite)
            try? FileManager.default.removeItem(at: f.root)
        }
        return f
    }
}

@MainActor
private struct ExternalImportFixture {
    let root: URL
    let defaults: UserDefaults
    let suite: String
    let settings: InstallationSettings

    init() throws {
        suite = UUID().uuidString
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        settings = InstallationSettings(directory: root.appendingPathComponent("settings"), defaults: defaults)
    }

    func ipa(name: String = "demo.ipa") throws -> URL {
        let url = root.appendingPathComponent(name)
        let archive = try Archive(url: url, accessMode: .create)
        let files = [
            "Payload/Demo.app/Info.plist": try PlistCodec.encodeXML([
                "CFBundleName": "Demo", "CFBundleIdentifier": "org.example.demo", "CFBundleExecutable": "Demo",
                "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.2", "CFBundleVersion": "3"
            ]),
            "Payload/Demo.app/Demo": ProvisioningIPAPreflightTests.macho()
        ]
        for (path, data) in files {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, count in
                Data(data[Int(position)..<min(Int(position) + count, data.count)])
            }
        }
        return url
    }
}

private final class ExternalImportGate: @unchecked Sendable {
    let entered = XCTestExpectation(description: "external IPA inspection")
    let release = DispatchSemaphore(value: 0)
}
