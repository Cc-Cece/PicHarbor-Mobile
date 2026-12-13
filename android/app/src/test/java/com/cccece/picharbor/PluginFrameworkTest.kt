package com.cccece.picharbor

import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class PluginFrameworkTest {
    @get:Rule
    val tempFolder = TemporaryFolder()

    private fun generateP256KeyPair(): KeyPair {
        val gen = KeyPairGenerator.getInstance("EC")
        gen.initialize(ECGenParameterSpec("secp256r1"))
        return gen.generateKeyPair()
    }

    private fun toFixed32(value: java.math.BigInteger): ByteArray {
        val raw = value.toByteArray()
        return when {
            raw.size == 32 -> raw
            raw.size > 32 -> raw.copyOfRange(raw.size - 32, raw.size)
            else -> ByteArray(32 - raw.size) + raw
        }
    }

    private fun trustedKeyFrom(keyId: String, keyPair: KeyPair): ModuleTrustedPublicKey {
        val pub = keyPair.public as ECPublicKey
        return ModuleTrustedPublicKey(
            keyId = keyId,
            xBase64Url = ModuleTrustedPublicKey.encodeBase64Url(toFixed32(pub.w.affineX)),
            yBase64Url = ModuleTrustedPublicKey.encodeBase64Url(toFixed32(pub.w.affineY)),
            trustTier = ModuleTrustTiers.OFFICIAL
        )
    }

    private fun buildSignedZip(
        manifestJson: String,
        extraFiles: Map<String, ByteArray> = emptyMap(),
        signingKey: KeyPair? = null,
        keyId: String = "test-official-2026",
        tamperFileAfterSigning: Pair<String, ByteArray>? = null
    ): ByteArray {
        val files = linkedMapOf<String, ByteArray>()
        files[PluginFrameworkConstants.MANIFEST_FILE_NAME] = manifestJson.toByteArray(Charsets.UTF_8)
        files.putAll(extraFiles)

        if (signingKey != null) {
            val manifest = ModuleManifestParser.parseAndValidate(manifestJson)
            val hashObj = JSONObject()
            files.toSortedMap().forEach { (rel, bytes) ->
                hashObj.put(rel, ModuleSignatureVerifier.sha256Hex(bytes))
            }
            val payload = JSONObject()
                .put("schema", 1)
                .put("app", "picharbor")
                .put("kind", "module")
                .put("module_id", manifest.id)
                .put("version", manifest.version)
                .put("trust_tier", manifest.trustTier)
                .put("files", hashObj)
            val payloadBytes = payload.toString().toByteArray(Charsets.UTF_8)
            val signer = Signature.getInstance("SHA256withECDSA")
            signer.initSign(signingKey.private)
            signer.update(payloadBytes)
            val derSig = signer.sign()
            val envelope = JSONObject()
                .put("key_id", keyId)
                .put("payload", Base64.getEncoder().encodeToString(payloadBytes))
                .put("signature", Base64.getEncoder().encodeToString(derSig))
            files[PluginFrameworkConstants.SIGNATURE_FILE_NAME] = envelope.toString(2).toByteArray(Charsets.UTF_8)
        }

        if (tamperFileAfterSigning != null) {
            files[tamperFileAfterSigning.first] = tamperFileAfterSigning.second
        }

        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zos ->
            for ((name, bytes) in files) {
                zos.putNextEntry(ZipEntry(name))
                zos.write(bytes)
                zos.closeEntry()
            }
        }
        return out.toByteArray()
    }

    private fun sampleDeclarativeManifest(id: String = "picharbor.demo.declarative"): String =
        JSONObject()
            .put("schemaVersion", 1)
            .put("id", id)
            .put("name", "Demo Declarative")
            .put("version", "1.2.0")
            .put("author", "PicHarbor Official")
            .put("trustTier", "official")
            .put("minHostApiVersion", "1.0")
            .put("execution", JSONObject().put("kind", "declarative"))
            .put("capabilities", JSONArray(listOf("settings.read", "settings.write", "status.report")))
            .put(
                "contributions",
                JSONObject().put(
                    "settings",
                    JSONArray().put(
                        JSONObject()
                            .put("key", "endpointName")
                            .put("type", "string")
                            .put("default", "default-node")
                            .put("label", "Endpoint Name")
                            .put("required", true)
                            .put("minLength", 2)
                    ).put(
                        JSONObject()
                            .put("key", "retryLimit")
                            .put("type", "integer")
                            .put("default", 3)
                            .put("label", "Retry Limit")
                            .put("min", 1)
                            .put("max", 10)
                    ).put(
                        JSONObject()
                            .put("key", "autoSync")
                            .put("type", "boolean")
                            .put("default", true)
                            .put("label", "Auto Sync")
                    )
                )
            )
            .toString()

    @Test
    fun officialNodeIsPreRegisteredWithExplicitInternalPrivileges() {
        val manager = PluginRegistryManager(tempFolder.newFolder("plugins-official"))
        val official = manager.pluginById(PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID)
        assertNotNull(official)
        assertTrue(official!!.isOfficial)
        assertTrue(official.isPreRegistered)
        assertFalse(official.canUninstall)
        assertEquals(ModuleLifecycleState.NOT_ENABLED, official.state)
        assertTrue(official.internalPrivileges.any { it.id == "host.proxy.managed_profile" })
        assertTrue(official.internalPrivileges.any { it.id == "host.credentials.secure_token" })
        assertTrue(official.internalPrivileges.any { it.id == "host.login_webview.proxy_route" })
        assertTrue(official.internalPrivileges.any { it.id == "host.telemetry.anonymized_upload" })

        manager.syncOfficialNodeState(
            isLoggedIn = true,
            isOfficialNodeActive = true,
            unavailableReason = null,
            hasBeenEnabledPreviously = true
        )
        assertEquals(ModuleLifecycleState.RUNNING, manager.pluginById(PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID)!!.state)

        manager.syncOfficialNodeState(
            isLoggedIn = true,
            isOfficialNodeActive = false,
            unavailableReason = OfficialNodeUnavailableReason.DISABLED,
            hasBeenEnabledPreviously = true
        )
        assertEquals(ModuleLifecycleState.DISABLED, manager.pluginById(PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID)!!.state)
    }

    @Test
    fun signatureVerificationRejectsUnsignedTamperedUntrustedKeyAndInvalidDer() = runBlocking {
        val keyPair = generateP256KeyPair()
        val verifier = ModuleSignatureVerifier(ModuleTrustKeyRing(listOf(trustedKeyFrom("test-official-2026", keyPair))))
        val manager = PluginRegistryManager(tempFolder.newFolder("plugins-sig"), verifier)

        // Unsigned package -> MODULE_SIGNATURE_MISSING
        val unsignedZip = buildSignedZip(sampleDeclarativeManifest("picharbor.demo.unsigned"), signingKey = null)
        val unsignedErr = assertThrows(ModuleFrameworkException::class.java) {
            runBlocking { manager.prepareImport(ByteArrayInputStream(unsignedZip)) }
        }
        assertEquals(ModuleErrorCodes.SIGNATURE_MISSING, unsignedErr.code)

        // Tampered file after signing -> MODULE_PACKAGE_INTEGRITY_FAILED
        val tamperedZip = buildSignedZip(
            sampleDeclarativeManifest("picharbor.demo.tampered"),
            extraFiles = mapOf("readme.txt" to "original".toByteArray()),
            signingKey = keyPair,
            tamperFileAfterSigning = "readme.txt" to "modified".toByteArray()
        )
        val tamperedErr = assertThrows(ModuleFrameworkException::class.java) {
            runBlocking { manager.prepareImport(ByteArrayInputStream(tamperedZip)) }
        }
        assertEquals(ModuleErrorCodes.PACKAGE_INTEGRITY_FAILED, tamperedErr.code)

        // Untrusted key ID -> MODULE_SIGNATURE_KEY
        val otherKeyZip = buildSignedZip(
            sampleDeclarativeManifest("picharbor.demo.untrusted"),
            signingKey = keyPair,
            keyId = "rogue-key"
        )
        val keyErr = assertThrows(ModuleFrameworkException::class.java) {
            runBlocking { manager.prepareImport(ByteArrayInputStream(otherKeyZip)) }
        }
        assertEquals(ModuleErrorCodes.SIGNATURE_KEY, keyErr.code)

        // Invalid DER check
        assertFalse(ModuleSignatureVerifier.isStrictDerEcdsaSignature(byteArrayOf(0x30, 0x02, 0x01, 0x02)))
    }

    @Test
    fun importRejectsNativeProcessAndJsSandboxExecutionLayers() = runBlocking {
        val keyPair = generateP256KeyPair()
        val verifier = ModuleSignatureVerifier(ModuleTrustKeyRing(listOf(trustedKeyFrom("test-official-2026", keyPair))))
        val manager = PluginRegistryManager(tempFolder.newFolder("plugins-layers"), verifier)

        val nativeManifest = JSONObject(sampleDeclarativeManifest("picharbor.demo.native"))
            .put("execution", JSONObject().put("kind", "native_process").put("entry", JSONObject().put("command", "@python")))
            .toString()
        val nativeZip = buildSignedZip(nativeManifest, signingKey = keyPair)
        val nativeErr = assertThrows(ModuleFrameworkException::class.java) {
            runBlocking { manager.prepareImport(ByteArrayInputStream(nativeZip)) }
        }
        assertEquals(ModuleErrorCodes.UNSUPPORTED_EXECUTION_LAYER, nativeErr.code)

        val jsManifest = JSONObject(sampleDeclarativeManifest("picharbor.demo.js"))
            .put("execution", JSONObject().put("kind", "js_sandbox").put("script", "index.js"))
            .toString()
        val jsZip = buildSignedZip(jsManifest, signingKey = keyPair)
        val jsErr = assertThrows(ModuleFrameworkException::class.java) {
            runBlocking { manager.prepareImport(ByteArrayInputStream(jsZip)) }
        }
        assertEquals(ModuleErrorCodes.UNSUPPORTED_EXECUTION_LAYER, jsErr.code)
    }

    @Test
    fun importAcceptsSignedDeclarativePluginAfterPermissionConfirmationAndPersistsSettings() = runBlocking {
        val keyPair = generateP256KeyPair()
        val verifier = ModuleSignatureVerifier(ModuleTrustKeyRing(listOf(trustedKeyFrom("test-official-2026", keyPair))))
        val root = tempFolder.newFolder("plugins-install")
        val manager = PluginRegistryManager(root, verifier)

        val zipBytes = buildSignedZip(sampleDeclarativeManifest("picharbor.demo.declarative"), signingKey = keyPair)
        val pending = manager.prepareImport(ByteArrayInputStream(zipBytes))
        assertEquals("picharbor.demo.declarative", pending.manifest.id)
        assertEquals(listOf("settings.read", "settings.write", "status.report"), pending.manifest.capabilities)
        // Not installed until user confirms permission dialog
        assertNull(manager.pluginById("picharbor.demo.declarative"))

        val installed = manager.confirmPendingImport(pending.token)
        assertEquals(ModuleLifecycleState.NOT_ENABLED, installed.state)
        assertFalse(installed.enabled)

        val running = manager.setPluginEnabled(installed.id, true)
        assertEquals(ModuleLifecycleState.RUNNING, running.state)
        assertTrue(running.enabled)

        val stopped = manager.setPluginEnabled(installed.id, false)
        assertEquals(ModuleLifecycleState.STOPPED, stopped.state)
        assertFalse(stopped.enabled)

        val saved = manager.savePluginSettings(
            installed.id,
            JSONObject().put("endpointName", "tokyo-relay").put("retryLimit", 5).put("autoSync", false)
        )
        assertEquals("tokyo-relay", saved.getString("endpointName"))
        assertEquals(5L, saved.getLong("retryLimit"))
        assertFalse(saved.getBoolean("autoSync"))

        // Reload from disk to verify persistence
        val reloaded = PluginRegistryManager(root, verifier).pluginById(installed.id)!!
        assertEquals("tokyo-relay", reloaded.settings.getString("endpointName"))
        assertEquals(5L, reloaded.settings.getLong("retryLimit"))
    }

    @Test
    fun importAcceptsSignedRemoteServerPluginAndRejectsZipSlip() = runBlocking {
        val keyPair = generateP256KeyPair()
        val verifier = ModuleSignatureVerifier(ModuleTrustKeyRing(listOf(trustedKeyFrom("test-official-2026", keyPair))))
        val manager = PluginRegistryManager(tempFolder.newFolder("plugins-remote"), verifier)

        val remoteManifest = JSONObject(sampleDeclarativeManifest("picharbor.demo.remote"))
            .put("execution", JSONObject().put("kind", "remote_server"))
            .toString()
        val remoteZip = buildSignedZip(remoteManifest, signingKey = keyPair)
        val pending = manager.prepareImport(ByteArrayInputStream(remoteZip))
        val installed = manager.confirmPendingImport(pending.token)
        assertEquals(ModuleExecutionLayers.REMOTE_SERVER, installed.manifest.execution.kind)
        assertEquals(ModuleLifecycleState.RUNNING, manager.setPluginEnabled(installed.id, true).state)

        // Zip-slip path traversal archive rejected
        val slipBytes = ByteArrayOutputStream().apply {
            ZipOutputStream(this).use { zos ->
                zos.putNextEntry(ZipEntry("../evil.txt"))
                zos.write("bad".toByteArray())
                zos.closeEntry()
            }
        }.toByteArray()
        val slipErr = assertThrows(ModuleFrameworkException::class.java) {
            runBlocking { manager.prepareImport(ByteArrayInputStream(slipBytes)) }
        }
        assertEquals(ModuleErrorCodes.ARCHIVE_INVALID, slipErr.code)
    }

    @Test
    fun hiddenPluginMechanismUnlockPersistenceRehideAndOfficialNodeExistingUser() = runBlocking {
        val keyPair = generateP256KeyPair()
        val verifier = ModuleSignatureVerifier(ModuleTrustKeyRing(listOf(trustedKeyFrom("test-official-2026", keyPair))))
        val hostDir = tempFolder.newFolder("plugins-hidden")
        val manager = PluginRegistryManager(hostDir, verifier)

        // Official Node is hidden by default for new users and filtered out of visiblePlugins.
        val official = manager.pluginById(PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID)
        assertNotNull(official)
        assertTrue(official!!.isHiddenByDefault)
        assertFalse(official.isUnlocked)
        assertEquals(
            "623e18d25c041cd49463286fbab6264980836d3e99914a5b15b3944513e415e2",
            official.manifest.unlockCodeSha256
        )
        assertFalse(manager.visiblePlugins.value.any { it.id == PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID })

        // Unlock code format validation: 8 ASCII alphanumeric chars with 4-6 digits, case/space insensitive.
        assertTrue(PluginUnlockCode.isValidFormat(" ab 1234 cd "))
        assertTrue(PluginUnlockCode.isValidFormat("a1b2c3d4"))
        assertTrue(PluginUnlockCode.isValidFormat("AB123456"))
        assertFalse(PluginUnlockCode.isValidFormat("ABC1234"))
        assertFalse(PluginUnlockCode.isValidFormat("ABCD123E"))
        assertFalse(PluginUnlockCode.isValidFormat("A1234567"))
        assertFalse(PluginUnlockCode.isValidFormat("AB12-345"))

        // Install a synthetic hidden plugin with a known test unlock code (never Official Node's plaintext).
        val testCodeHash = PluginUnlockCode.sha256Hex("XY1234ZW")
        val hiddenManifest = JSONObject(sampleDeclarativeManifest("picharbor.demo.hidden"))
            .put("hiddenByDefault", true)
            .put("unlockCodeSha256", testCodeHash)
            .toString()
        val hiddenZip = buildSignedZip(hiddenManifest, signingKey = keyPair)
        val pending = manager.prepareImport(ByteArrayInputStream(hiddenZip))
        manager.confirmPendingImport(pending.token)

        // Hidden plugin is registered but filtered out of visiblePlugins before unlock.
        assertNotNull(manager.pluginById("picharbor.demo.hidden"))
        assertFalse(manager.visiblePlugins.value.any { it.id == "picharbor.demo.hidden" })

        // Mismatching valid-format code fails.
        val mismatchErr = assertThrows(ModuleFrameworkException::class.java) {
            runBlocking { manager.unlockPlugin("ZZ9876YY") }
        }
        assertEquals(ModuleErrorCodes.UNLOCK_CODE_MISMATCH, mismatchErr.code)

        // Lowercase + whitespace code normalizes, matches SHA-256, unlocks, and persists across reload.
        val unlocked = manager.unlockPlugin(" xy 1234 zw ")
        assertEquals("picharbor.demo.hidden", unlocked.id)
        assertTrue(unlocked.isUnlocked)
        assertTrue(unlocked.canRehide)
        assertTrue(manager.visiblePlugins.value.any { it.id == "picharbor.demo.hidden" })

        val reloaded = PluginRegistryManager(hostDir, verifier)
        assertTrue(reloaded.visiblePlugins.value.any { it.id == "picharbor.demo.hidden" })

        // Re-hide removes it from visiblePlugins and persists across reload until code is entered again.
        reloaded.rehidePlugin("picharbor.demo.hidden")
        assertFalse(reloaded.visiblePlugins.value.any { it.id == "picharbor.demo.hidden" })
        val afterRehide = PluginRegistryManager(hostDir, verifier)
        assertFalse(afterRehide.visiblePlugins.value.any { it.id == "picharbor.demo.hidden" })

        // Existing logged-in / enabled Official Node user sees Official Node directly without entering code.
        val existingHost = PluginRegistryManager(tempFolder.newFolder("plugins-hidden-existing"))
        assertFalse(existingHost.visiblePlugins.value.any { it.id == PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID })
        existingHost.syncOfficialNodeState(
            isLoggedIn = true,
            isOfficialNodeActive = false,
            unavailableReason = null,
            hasBeenEnabledPreviously = true
        )
        assertTrue(existingHost.visiblePlugins.value.any { it.id == PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID })

        // Re-hiding Official Node keeps it hidden even if syncOfficialNodeState runs again.
        existingHost.rehidePlugin(PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID)
        assertFalse(existingHost.visiblePlugins.value.any { it.id == PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID })
        existingHost.syncOfficialNodeState(
            isLoggedIn = true,
            isOfficialNodeActive = false,
            unavailableReason = null,
            hasBeenEnabledPreviously = true
        )
        assertFalse(existingHost.visiblePlugins.value.any { it.id == PluginFrameworkConstants.OFFICIAL_NODE_PLUGIN_ID })
    }
}
