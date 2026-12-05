package com.cccece.picharbor

data class SavedComputer(
    val host: String,
    val port: Int,
    val fingerprint: String,
    val name: String
) {
    fun toTarget(): ComputerTarget = ComputerTarget(host, port, fingerprint, "")
}

data class LiveLinkConnectedPeer(
    val name: String,
    val host: String,
    val port: Int,
    val fingerprint: String
)

sealed interface LiveLinkIdentityBinding {
    val canTransfer: Boolean
    val isBound: Boolean
    val isTemporary: Boolean

    data class Bound(val code: String, val isDeterministic: Boolean = true) : LiveLinkIdentityBinding {
        override val canTransfer: Boolean = true
        override val isBound: Boolean = true
        override val isTemporary: Boolean = false
    }

    data class Unbound(val conflict: Boolean = false, val temporaryArchiveId: String? = null) : LiveLinkIdentityBinding {
        override val canTransfer: Boolean = false
        override val isBound: Boolean = false
        override val isTemporary: Boolean = false
    }

    data class Temporary(val temporaryArchiveId: String? = null, val conflict: Boolean = false) : LiveLinkIdentityBinding {
        override val canTransfer: Boolean = true
        override val isBound: Boolean = false
        override val isTemporary: Boolean = true
    }
}

enum class LiveLinkFailureReason {
    OFFLINE,
    IP_CHANGED,
    PAIRING_INVALID,
    CERTIFICATE_MISMATCH,
    PROTOCOL_INCOMPATIBLE,
    NETWORK
}

sealed interface LiveLinkConnectionPhase {
    data object Unpaired : LiveLinkConnectionPhase
    data class Connecting(
        val name: String,
        val host: String,
        val port: Int,
        val discovering: Boolean = false
    ) : LiveLinkConnectionPhase
    data class Connected(
        val peer: LiveLinkConnectedPeer,
        val identity: LiveLinkIdentityBinding
    ) : LiveLinkConnectionPhase
    data class Failed(
        val reason: LiveLinkFailureReason,
        val saved: SavedComputer? = null
    ) : LiveLinkConnectionPhase
}

data class LiveLinkHelloOutcome(
    val archiveId: String?,
    val deliver: String?,
    val conflict: Boolean,
    val temporary: Boolean,
    val temporaryArchiveId: String?
)

/** Pure connection state machine for the two-step LiveLink flow (isomorphic to iOS). */
class LiveLinkStateMachine {
    var phase: LiveLinkConnectionPhase = LiveLinkConnectionPhase.Unpaired
        private set
    var disconnectedDuringTransfer: Boolean = false
        private set

    val isConnected: Boolean
        get() = phase is LiveLinkConnectionPhase.Connected

    val isConnecting: Boolean
        get() = phase is LiveLinkConnectionPhase.Connecting

    val canTransfer: Boolean
        get() = (phase as? LiveLinkConnectionPhase.Connected)?.identity?.canTransfer == true

    val connectedPeer: LiveLinkConnectedPeer?
        get() = (phase as? LiveLinkConnectionPhase.Connected)?.peer

    val identityBinding: LiveLinkIdentityBinding?
        get() = (phase as? LiveLinkConnectionPhase.Connected)?.identity

    fun onAppear(saved: SavedComputer?) {
        disconnectedDuringTransfer = false
        when (phase) {
            is LiveLinkConnectionPhase.Connected,
            is LiveLinkConnectionPhase.Connecting -> return
            is LiveLinkConnectionPhase.Unpaired,
            is LiveLinkConnectionPhase.Failed -> {
                phase = if (saved != null) {
                    LiveLinkConnectionPhase.Connecting(saved.name, saved.host, saved.port, discovering = false)
                } else {
                    LiveLinkConnectionPhase.Unpaired
                }
            }
        }
    }

    fun startConnecting(name: String, host: String, port: Int) {
        disconnectedDuringTransfer = false
        phase = LiveLinkConnectionPhase.Connecting(name.ifBlank { host }, host, port, discovering = false)
    }

    fun beginDiscovery(name: String, host: String, port: Int) {
        phase = LiveLinkConnectionPhase.Connecting(name.ifBlank { host }, host, port, discovering = true)
    }

    fun discoverySucceeded(name: String, host: String, port: Int) {
        phase = LiveLinkConnectionPhase.Connecting(name.ifBlank { host }, host, port, discovering = false)
    }

    fun discoveryFailed(saved: SavedComputer?) {
        phase = LiveLinkConnectionPhase.Failed(LiveLinkFailureReason.IP_CHANGED, saved)
    }

    fun handshakeSucceeded(peer: LiveLinkConnectedPeer, hello: LiveLinkHelloOutcome, localCode: String?) {
        disconnectedDuringTransfer = false
        val resolvedCode = displayCode(hello.archiveId) ?: displayCode(localCode)
        val identity = if (!hello.temporary && !hello.conflict && resolvedCode != null) {
            LiveLinkIdentityBinding.Bound(
                code = resolvedCode,
                isDeterministic = DeviceCodeIdentity.isValidDeviceCode(resolvedCode)
            )
        } else {
            val prev = phase as? LiveLinkConnectionPhase.Connected
            if (prev != null && prev.peer.fingerprint == peer.fingerprint && prev.identity is LiveLinkIdentityBinding.Temporary) {
                LiveLinkIdentityBinding.Temporary(hello.temporaryArchiveId, hello.conflict)
            } else {
                LiveLinkIdentityBinding.Unbound(hello.conflict, hello.temporaryArchiveId)
            }
        }
        phase = LiveLinkConnectionPhase.Connected(peer, identity)
    }

    fun handshakeFailed(reason: LiveLinkFailureReason, saved: SavedComputer?) {
        phase = LiveLinkConnectionPhase.Failed(reason, saved)
    }

    fun continueAsTemporary() {
        val current = phase as? LiveLinkConnectionPhase.Connected ?: return
        val unbound = current.identity as? LiveLinkIdentityBinding.Unbound ?: return
        phase = LiveLinkConnectionPhase.Connected(
            current.peer,
            LiveLinkIdentityBinding.Temporary(unbound.temporaryArchiveId, unbound.conflict)
        )
    }

    fun identityBound(code: String) {
        val current = phase as? LiveLinkConnectionPhase.Connected ?: return
        val cleaned = displayCode(code) ?: code.trim()
        if (cleaned.isEmpty()) return
        phase = LiveLinkConnectionPhase.Connected(
            current.peer,
            LiveLinkIdentityBinding.Bound(
                code = cleaned,
                isDeterministic = DeviceCodeIdentity.isValidDeviceCode(cleaned)
            )
        )
    }

    fun transferDisconnected(reason: LiveLinkFailureReason, saved: SavedComputer?) {
        disconnectedDuringTransfer = true
        phase = LiveLinkConnectionPhase.Failed(reason, saved)
    }

    fun disconnect() {
        disconnectedDuringTransfer = false
        phase = LiveLinkConnectionPhase.Unpaired
    }

    fun retry(saved: SavedComputer?) {
        disconnectedDuringTransfer = false
        phase = if (saved != null) {
            LiveLinkConnectionPhase.Connecting(saved.name, saved.host, saved.port, discovering = false)
        } else {
            LiveLinkConnectionPhase.Unpaired
        }
    }

    companion object {
        fun displayCode(raw: String?): String? {
            if (raw.isNullOrBlank()) return null
            val trimmed = raw.trim()
            if (DeviceCodeIdentity.isTemporaryDeviceId(trimmed)) return null
            return DeviceCodeIdentity.stripAndroidPrefix(trimmed)
        }
    }
}
