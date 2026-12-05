package com.cccece.picharbor

import org.junit.Assert.*
import org.junit.Test

class LiveLinkTwoStepTest {
    private val sampleFp = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    private val saved = SavedComputer("192.168.1.20", 48291, sampleFp, "Studio-PC")
    private val peer = LiveLinkConnectedPeer("Studio-PC", "192.168.1.20", 48291, sampleFp)

    @Test
    fun stateMachineUnpairedWhenNoSavedComputer() {
        val sm = LiveLinkStateMachine()
        sm.onAppear(null)
        assertEquals(LiveLinkConnectionPhase.Unpaired, sm.phase)
        assertFalse(sm.isConnected)
        assertFalse(sm.canTransfer)
    }

    @Test
    fun stateMachineAutoConnectsAndTransitionsThroughDiscoveryAndBound() {
        val sm = LiveLinkStateMachine()
        sm.onAppear(saved)
        assertEquals(LiveLinkConnectionPhase.Connecting("Studio-PC", "192.168.1.20", 48291, discovering = false), sm.phase)

        sm.beginDiscovery("Studio-PC", "192.168.1.20", 48291)
        assertEquals(LiveLinkConnectionPhase.Connecting("Studio-PC", "192.168.1.20", 48291, discovering = true), sm.phase)

        sm.discoverySucceeded("Studio-PC", "192.168.1.88", 48291)
        assertEquals(LiveLinkConnectionPhase.Connecting("Studio-PC", "192.168.1.88", 48291, discovering = false), sm.phase)

        val updatedPeer = peer.copy(host = "192.168.1.88")
        val hello = LiveLinkHelloOutcome("android:K7M3P9", null, conflict = false, temporary = false, temporaryArchiveId = null)
        sm.handshakeSucceeded(updatedPeer, hello, localCode = "K7M3P9")
        assertTrue(sm.isConnected)
        assertTrue(sm.canTransfer)
        val connected = sm.phase as LiveLinkConnectionPhase.Connected
        assertEquals(LiveLinkIdentityBinding.Bound("K7M3P9", isDeterministic = true), connected.identity)
    }

    @Test
    fun stateMachineUnboundToTemporaryToBound() {
        val sm = LiveLinkStateMachine()
        sm.startConnecting("Studio-PC", "192.168.1.20", 48291)
        val hello = LiveLinkHelloOutcome(null, null, conflict = false, temporary = true, temporaryArchiveId = "temp:android:PIXEL-8")
        sm.handshakeSucceeded(peer, hello, localCode = null)

        assertTrue(sm.isConnected)
        assertFalse(sm.canTransfer)
        assertTrue(sm.identityBinding is LiveLinkIdentityBinding.Unbound)

        sm.continueAsTemporary()
        assertTrue(sm.canTransfer)
        assertTrue(sm.identityBinding is LiveLinkIdentityBinding.Temporary)

        sm.identityBound("android:W9R4X2")
        assertTrue(sm.canTransfer)
        assertEquals(LiveLinkIdentityBinding.Bound("W9R4X2", isDeterministic = true), sm.identityBinding)
    }

    @Test
    fun stateMachineTransferDisconnectReturnsToStepOneAndAllowsRetry() {
        val sm = LiveLinkStateMachine()
        sm.handshakeSucceeded(peer, LiveLinkHelloOutcome("android:K7M3P9", null, false, false, null), "K7M3P9")
        assertTrue(sm.canTransfer)

        sm.transferDisconnected(LiveLinkFailureReason.OFFLINE, saved)
        assertFalse(sm.isConnected)
        assertFalse(sm.canTransfer)
        assertTrue(sm.disconnectedDuringTransfer)
        assertEquals(LiveLinkConnectionPhase.Failed(LiveLinkFailureReason.OFFLINE, saved), sm.phase)

        sm.retry(saved)
        assertFalse(sm.disconnectedDuringTransfer)
        assertEquals(LiveLinkConnectionPhase.Connecting("Studio-PC", "192.168.1.20", 48291, discovering = false), sm.phase)

        sm.disconnect()
        assertEquals(LiveLinkConnectionPhase.Unpaired, sm.phase)
    }

    @Test
    fun stateMachineHandlesAllFailureReasons() {
        val sm = LiveLinkStateMachine()
        for (reason in LiveLinkFailureReason.entries) {
            sm.handshakeFailed(reason, saved)
            assertEquals(LiveLinkConnectionPhase.Failed(reason, saved), sm.phase)
            assertFalse(sm.canTransfer)
        }
        sm.discoveryFailed(saved)
        assertEquals(LiveLinkConnectionPhase.Failed(LiveLinkFailureReason.IP_CHANGED, saved), sm.phase)
    }

    @Test
    fun deviceCodeIdentityDeterministicAndExcludesAmbiguousChars() {
        val code1 = DeviceCodeIdentity.deriveAndroidCode("Pixel 8 Pro", "13800138000")
        val code2 = DeviceCodeIdentity.deriveAndroidCode("  pixel  8 pro ", "+86 138-0013-8000")
        val code3 = DeviceCodeIdentity.deriveAndroidCode("PIXEL-8-PRO", "0086 138 0013 8000")
        assertNotNull(code1)
        assertEquals(code1, code2)
        assertEquals(code1, code3)
        assertEquals(6, code1!!.length)
        assertTrue(DeviceCodeIdentity.isValidDeviceCode(code1))
        for (ambiguous in listOf('0', 'O', '1', 'I')) {
            assertFalse("Code should not contain $ambiguous", code1.contains(ambiguous))
        }
        assertNull(DeviceCodeIdentity.deriveAndroidCode("Pixel 8", "12345"))

        val ios1 = DeviceCodeIdentity.deriveIPhoneCode("c02z1234abcd")
        val ios2 = DeviceCodeIdentity.deriveIPhoneCode(" C02Z-1234-ABCD ")
        assertNotNull(ios1)
        assertEquals(ios1, ios2)
        assertTrue(DeviceCodeIdentity.isValidDeviceCode(ios1))
        assertNull(DeviceCodeIdentity.deriveIPhoneCode("12345"))
    }

    @Test
    fun discoveryParserMatchesFingerprintAndRejectsMismatch() {
        val matched = LiveLinkDiscoveryParser.match(
            txt = mapOf("fp" to sampleFp, "name" to "Yuto-PC", "v" to "1"),
            expectedFingerprint = sampleFp.uppercase(),
            host = "192.168.1.99",
            port = 51234
        )
        assertNotNull(matched)
        assertEquals("192.168.1.99", matched!!.host)
        assertEquals(51234, matched.port)
        assertEquals("Yuto-PC", matched.name)

        assertNull(LiveLinkDiscoveryParser.match(
            txt = mapOf("fp" to "f".repeat(64), "name" to "Other", "v" to "1"),
            expectedFingerprint = sampleFp,
            host = "192.168.1.99",
            port = 51234
        ))
        assertNull(LiveLinkDiscoveryParser.match(
            txt = mapOf("fp" to sampleFp, "name" to "Yuto-PC", "v" to "2"),
            expectedFingerprint = sampleFp,
            host = "192.168.1.99",
            port = 51234
        ))
        assertNull(LiveLinkDiscoveryParser.match(
            txt = mapOf("fp" to sampleFp, "name" to "Yuto-PC", "v" to "1"),
            expectedFingerprint = sampleFp,
            host = "not-an-ip",
            port = 51234
        ))
    }
}
