import CryptoKit
import XCTest
@testable import PicHarbor

@MainActor
final class PluginFrameworkTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("PluginFrameworkTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    private func sampleDeclarativeManifestData(id: String = "picharbor.demo.declarative", executionKind: String = "declarative") throws -> Data {
        let obj: [String: Any] = [
            "schemaVersion": 1,
            "id": id,
            "name": "Demo Plugin",
            "version": "1.2.0",
            "author": "PicHarbor Official",
            "trustTier": "official",
            "minHostApiVersion": "1.0",
            "execution": ["kind": executionKind],
            "capabilities": ["settings.read", "settings.write", "status.report"],
            "contributions": [
                "settings": [
                    [
                        "key": "endpointName",
                        "type": "string",
                        "default": "default-node",
                        "label": "Endpoint Name",
                        "required": true,
                        "minLength": 2,
                    ],
                    [
                        "key": "retryLimit",
                        "type": "integer",
                        "default": 3,
                        "label": "Retry Limit",
                        "min": 1,
                        "max": 10,
                    ],
                    [
                        "key": "autoSync",
                        "type": "boolean",
                        "default": true,
                        "label": "Auto Sync",
                    ],
                ]
            ],
        ]
        return try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    }

    private func buildPackageZip(
        manifestData: Data,
        extraFiles: [String: Data] = [:],
        signingKey: P256.Signing.PrivateKey? = nil,
        keyID: String = "test-official-2026",
        tamperFileAfterSigning: (String, Data)? = nil
    ) throws -> URL {
        let pkgDir = tempRoot.appendingPathComponent("pkg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pkgDir, withIntermediateDirectories: true)
        try manifestData.write(to: pkgDir.appendingPathComponent(PluginFrameworkConstants.manifestFileName))
        for (rel, content) in extraFiles {
            let fileURL = pkgDir.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: fileURL)
        }
        if let signingKey {
            _ = try ModuleSignatureVerifier.signPackageDirectory(pkgDir, privateKey: signingKey, keyID: keyID)
        }
        if let (rel, content) = tamperFileAfterSigning {
            try content.write(to: pkgDir.appendingPathComponent(rel))
        }
        let zipURL = tempRoot.appendingPathComponent("pkg-\(UUID().uuidString).zip")
        try PluginZipArchive.createZip(from: pkgDir, to: zipURL)
        return zipURL
    }

    func testOfficialNodeIsPreRegisteredWithExplicitInternalPrivileges() {
        let manager = PluginRegistryManager(rootDirectory: tempRoot.appendingPathComponent("host-official"))
        let official = manager.plugin(id: PluginFrameworkConstants.officialNodePluginID)
        XCTAssertNotNil(official)
        XCTAssertEqual(official?.isOfficial, true)
        XCTAssertEqual(official?.isPreRegistered, true)
        XCTAssertEqual(official?.canUninstall, false)
        XCTAssertEqual(official?.state, .notEnabled)
        XCTAssertTrue(official?.internalPrivileges.contains { $0.id == "host.proxy.managed_profile" } == true)
        XCTAssertTrue(official?.internalPrivileges.contains { $0.id == "host.credentials.secure_token" } == true)
        XCTAssertTrue(official?.internalPrivileges.contains { $0.id == "host.login_webview.proxy_route" } == true)
        XCTAssertTrue(official?.internalPrivileges.contains { $0.id == "host.telemetry.anonymized_upload" } == true)

        manager.syncOfficialNodeState(
            isLoggedIn: true,
            isOfficialNodeActive: true,
            unavailableReason: nil,
            hasBeenEnabledPreviously: true
        )
        XCTAssertEqual(manager.plugin(id: PluginFrameworkConstants.officialNodePluginID)?.state, .running)

        manager.syncOfficialNodeState(
            isLoggedIn: true,
            isOfficialNodeActive: false,
            unavailableReason: .disabled,
            hasBeenEnabledPreviously: true
        )
        XCTAssertEqual(manager.plugin(id: PluginFrameworkConstants.officialNodePluginID)?.state, .disabled)
    }

    func testSignatureVerificationRejectsUnsignedTamperedUntrustedKeyAndInvalidDer() throws {
        let key = P256.Signing.PrivateKey()
        let trusted = ModuleTrustedPublicKey.fromP256(keyID: "test-official-2026", publicKey: key.publicKey)
        let verifier = ModuleSignatureVerifier(keyRing: ModuleTrustKeyRing(trustedKeys: [trusted]))
        let manager = PluginRegistryManager(rootDirectory: tempRoot.appendingPathComponent("host-sig"), verifier: verifier)

        // Unsigned package -> MODULE_SIGNATURE_MISSING
        let unsignedZip = try buildPackageZip(manifestData: try sampleDeclarativeManifestData(id: "picharbor.demo.unsigned"))
        XCTAssertThrowsError(try manager.prepareImport(zipURL: unsignedZip)) { error in
            XCTAssertEqual((error as? ModuleFrameworkError)?.code, ModuleErrorCodes.signatureMissing)
        }

        // Tampered file -> MODULE_PACKAGE_INTEGRITY_FAILED
        let tamperedZip = try buildPackageZip(
            manifestData: try sampleDeclarativeManifestData(id: "picharbor.demo.tampered"),
            extraFiles: ["readme.txt": Data("original".utf8)],
            signingKey: key,
            tamperFileAfterSigning: ("readme.txt", Data("modified".utf8))
        )
        XCTAssertThrowsError(try manager.prepareImport(zipURL: tamperedZip)) { error in
            XCTAssertEqual((error as? ModuleFrameworkError)?.code, ModuleErrorCodes.packageIntegrityFailed)
        }

        // Untrusted key -> MODULE_SIGNATURE_KEY
        let untrustedZip = try buildPackageZip(
            manifestData: try sampleDeclarativeManifestData(id: "picharbor.demo.untrusted"),
            signingKey: key,
            keyID: "rogue-key"
        )
        XCTAssertThrowsError(try manager.prepareImport(zipURL: untrustedZip)) { error in
            XCTAssertEqual((error as? ModuleFrameworkError)?.code, ModuleErrorCodes.signatureKey)
        }

        // Strict DER check
        XCTAssertFalse(ModuleSignatureVerifier.isStrictDerEcdsaSignature(Data([0x30, 0x02, 0x01, 0x02])))
    }

    func testImportRejectsNativeProcessAndJsSandboxExecutionLayers() throws {
        let key = P256.Signing.PrivateKey()
        let trusted = ModuleTrustedPublicKey.fromP256(keyID: "test-official-2026", publicKey: key.publicKey)
        let verifier = ModuleSignatureVerifier(keyRing: ModuleTrustKeyRing(trustedKeys: [trusted]))
        let manager = PluginRegistryManager(rootDirectory: tempRoot.appendingPathComponent("host-layers"), verifier: verifier)

        let nativeZip = try buildPackageZip(
            manifestData: try sampleDeclarativeManifestData(id: "picharbor.demo.native", executionKind: "native_process"),
            signingKey: key
        )
        XCTAssertThrowsError(try manager.prepareImport(zipURL: nativeZip)) { error in
            XCTAssertEqual((error as? ModuleFrameworkError)?.code, ModuleErrorCodes.unsupportedExecutionLayer)
        }

        let jsZip = try buildPackageZip(
            manifestData: try sampleDeclarativeManifestData(id: "picharbor.demo.js", executionKind: "js_sandbox"),
            signingKey: key
        )
        XCTAssertThrowsError(try manager.prepareImport(zipURL: jsZip)) { error in
            XCTAssertEqual((error as? ModuleFrameworkError)?.code, ModuleErrorCodes.unsupportedExecutionLayer)
        }
    }

    func testImportAcceptsSignedDeclarativePluginAfterPermissionConfirmationAndPersistsSettings() throws {
        let key = P256.Signing.PrivateKey()
        let trusted = ModuleTrustedPublicKey.fromP256(keyID: "test-official-2026", publicKey: key.publicKey)
        let verifier = ModuleSignatureVerifier(keyRing: ModuleTrustKeyRing(trustedKeys: [trusted]))
        let hostDir = tempRoot.appendingPathComponent("host-install")
        let manager = PluginRegistryManager(rootDirectory: hostDir, verifier: verifier)

        let zipURL = try buildPackageZip(
            manifestData: try sampleDeclarativeManifestData(id: "picharbor.demo.declarative"),
            signingKey: key
        )
        let pending = try manager.prepareImport(zipURL: zipURL)
        XCTAssertEqual(pending.manifest.id, "picharbor.demo.declarative")
        XCTAssertEqual(pending.manifest.declaredCapabilities, ["settings.read", "settings.write", "status.report"])
        // Must not be installed prior to explicit user confirmation.
        XCTAssertNil(manager.plugin(id: "picharbor.demo.declarative"))

        let installed = try manager.confirmPendingImport(token: pending.token)
        XCTAssertEqual(installed.state, .notEnabled)
        XCTAssertFalse(installed.enabled)

        let running = try manager.setPluginEnabled(pluginID: installed.id, enabled: true)
        XCTAssertEqual(running.state, .running)

        let stopped = try manager.setPluginEnabled(pluginID: installed.id, enabled: false)
        XCTAssertEqual(stopped.state, .stopped)

        let saved = try manager.savePluginSettings(
            pluginID: installed.id,
            patch: [
                "endpointName": .string("tokyo-relay"),
                "retryLimit": .integer(5),
                "autoSync": .boolean(false),
            ]
        )
        XCTAssertEqual(saved["endpointName"], .string("tokyo-relay"))
        XCTAssertEqual(saved["retryLimit"], .integer(5))
        XCTAssertEqual(saved["autoSync"], .boolean(false))

        let reloaded = PluginRegistryManager(rootDirectory: hostDir, verifier: verifier).plugin(id: installed.id)
        XCTAssertEqual(reloaded?.settings["endpointName"], .string("tokyo-relay"))
        XCTAssertEqual(reloaded?.settings["retryLimit"], .integer(5))
    }

    func testImportAcceptsSignedRemoteServerPluginAndRejectsZipSlip() throws {
        let key = P256.Signing.PrivateKey()
        let trusted = ModuleTrustedPublicKey.fromP256(keyID: "test-official-2026", publicKey: key.publicKey)
        let verifier = ModuleSignatureVerifier(keyRing: ModuleTrustKeyRing(trustedKeys: [trusted]))
        let manager = PluginRegistryManager(rootDirectory: tempRoot.appendingPathComponent("host-remote"), verifier: verifier)

        let remoteZip = try buildPackageZip(
            manifestData: try sampleDeclarativeManifestData(id: "picharbor.demo.remote", executionKind: "remote_server"),
            signingKey: key
        )
        let pending = try manager.prepareImport(zipURL: remoteZip)
        let installed = try manager.confirmPendingImport(token: pending.token)
        XCTAssertEqual(installed.manifest.execution.kind, ModuleExecutionLayers.remoteServer)
        XCTAssertEqual(try manager.setPluginEnabled(pluginID: installed.id, enabled: true).state, .running)

        let slipURL = tempRoot.appendingPathComponent("slip.zip")
        try PluginZipArchive.writeStoredZip(entries: [("../evil.txt", Data("bad".utf8))], to: slipURL)
        XCTAssertThrowsError(try manager.prepareImport(zipURL: slipURL)) { error in
            XCTAssertEqual((error as? ModuleFrameworkError)?.code, ModuleErrorCodes.archiveInvalid)
        }
    }

    func testHiddenPluginFilteringUnlockPersistenceRehideAndExistingOfficialNodeUser() throws {
        let hostDir = tempRoot.appendingPathComponent("host-hidden")
        let key = P256.Signing.PrivateKey()
        let trusted = ModuleTrustedPublicKey.fromP256(keyID: "test-official-2026", publicKey: key.publicKey)
        let verifier = ModuleSignatureVerifier(keyRing: ModuleTrustKeyRing(trustedKeys: [trusted]))
        let manager = PluginRegistryManager(rootDirectory: hostDir, verifier: verifier)

        // Official Node is hidden by default for fresh users and exposes only its SHA-256 unlock hash.
        let official = try XCTUnwrap(manager.plugin(id: PluginFrameworkConstants.officialNodePluginID))
        XCTAssertTrue(official.isHiddenByDefault)
        XCTAssertFalse(official.isUnlocked)
        XCTAssertEqual(official.manifest.unlockCodeSha256, "623e18d25c041cd49463286fbab6264980836d3e99914a5b15b3944513e415e2")
        XCTAssertFalse(manager.visiblePlugins.contains { $0.id == PluginFrameworkConstants.officialNodePluginID })

        // Unlock code format validation: 8 ASCII alphanumeric chars with 4-6 digits, case/space insensitive.
        XCTAssertTrue(PluginUnlockCode.isValidFormat(" ab 1234 cd "))
        XCTAssertTrue(PluginUnlockCode.isValidFormat("a1b2c3d4"))
        XCTAssertTrue(PluginUnlockCode.isValidFormat("AB123456"))
        XCTAssertFalse(PluginUnlockCode.isValidFormat("ABC1234"))      // too short
        XCTAssertFalse(PluginUnlockCode.isValidFormat("ABCD123E"))     // only 3 digits
        XCTAssertFalse(PluginUnlockCode.isValidFormat("A1234567"))     // 7 digits
        XCTAssertFalse(PluginUnlockCode.isValidFormat("AB12-345"))     // non-alphanumeric

        // Install a synthetic hidden plugin with a known test unlock code (never Official Node's plaintext).
        let testCodeHash = PluginUnlockCode.sha256Hex(for: "XY1234ZW")
        let hiddenManifestObj: [String: Any] = [
            "schemaVersion": 1,
            "id": "picharbor.demo.hidden",
            "name": "Hidden Demo",
            "version": "1.0.0",
            "author": "PicHarbor Official",
            "trustTier": "official",
            "minHostApiVersion": "1.0",
            "execution": ["kind": "declarative"],
            "capabilities": ["status.report"],
            "hiddenByDefault": true,
            "unlockCodeSha256": testCodeHash,
        ]
        let hiddenManifestData = try JSONSerialization.data(withJSONObject: hiddenManifestObj, options: [.sortedKeys])
        let hiddenZip = try buildPackageZip(manifestData: hiddenManifestData, signingKey: key)
        let pending = try manager.prepareImport(zipURL: hiddenZip)
        _ = try manager.confirmPendingImport(token: pending.token)

        // Hidden plugin is registered but filtered out of visiblePlugins before unlock.
        XCTAssertNotNil(manager.plugin(id: "picharbor.demo.hidden"))
        XCTAssertFalse(manager.visiblePlugins.contains { $0.id == "picharbor.demo.hidden" })

        // Mismatching valid-format code fails.
        XCTAssertThrowsError(try manager.unlockPlugin(code: "ZZ9876YY")) { error in
            XCTAssertEqual((error as? ModuleFrameworkError)?.code, ModuleErrorCodes.unlockCodeMismatch)
        }

        // Lowercase + whitespace code normalizes, matches SHA-256, unlocks, and persists across reload.
        let unlocked = try manager.unlockPlugin(code: " xy 1234 zw ")
        XCTAssertEqual(unlocked.id, "picharbor.demo.hidden")
        XCTAssertTrue(unlocked.isUnlocked)
        XCTAssertTrue(unlocked.canRehide)
        XCTAssertTrue(manager.visiblePlugins.contains { $0.id == "picharbor.demo.hidden" })

        let reloaded = PluginRegistryManager(rootDirectory: hostDir, verifier: verifier)
        XCTAssertTrue(reloaded.visiblePlugins.contains { $0.id == "picharbor.demo.hidden" })

        // Re-hide removes it from visiblePlugins and persists across reload until code is entered again.
        try reloaded.rehidePlugin(pluginID: "picharbor.demo.hidden")
        XCTAssertFalse(reloaded.visiblePlugins.contains { $0.id == "picharbor.demo.hidden" })
        let afterRehide = PluginRegistryManager(rootDirectory: hostDir, verifier: verifier)
        XCTAssertFalse(afterRehide.visiblePlugins.contains { $0.id == "picharbor.demo.hidden" })

        // Existing logged-in / enabled Official Node user sees Official Node directly without entering code.
        let existingHost = PluginRegistryManager(rootDirectory: tempRoot.appendingPathComponent("host-existing"))
        XCTAssertFalse(existingHost.visiblePlugins.contains { $0.id == PluginFrameworkConstants.officialNodePluginID })
        existingHost.syncOfficialNodeState(
            isLoggedIn: true,
            isOfficialNodeActive: false,
            unavailableReason: nil,
            hasBeenEnabledPreviously: true
        )
        XCTAssertTrue(existingHost.visiblePlugins.contains { $0.id == PluginFrameworkConstants.officialNodePluginID })

        // Re-hiding Official Node keeps it hidden even if syncOfficialNodeState runs again.
        try existingHost.rehidePlugin(pluginID: PluginFrameworkConstants.officialNodePluginID)
        XCTAssertFalse(existingHost.visiblePlugins.contains { $0.id == PluginFrameworkConstants.officialNodePluginID })
        existingHost.syncOfficialNodeState(
            isLoggedIn: true,
            isOfficialNodeActive: false,
            unavailableReason: nil,
            hasBeenEnabledPreviously: true
        )
        XCTAssertFalse(existingHost.visiblePlugins.contains { $0.id == PluginFrameworkConstants.officialNodePluginID })
    }
}
