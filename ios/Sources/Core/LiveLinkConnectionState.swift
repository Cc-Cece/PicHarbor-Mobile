import Foundation

struct SavedComputer: Codable, Equatable {
    var host: String
    var port: Int
    var fingerprint: String
    var name: String
}

struct LiveLinkConnectedPeer: Equatable {
    var name: String
    var host: String
    var port: Int
    var fingerprint: String
}

enum LiveLinkIdentityBinding: Equatable {
    case bound(code: String)
    case unbound(conflict: Bool, temporaryArchiveId: String?)
    case temporary(temporaryArchiveId: String?, conflict: Bool)

    var canTransfer: Bool {
        switch self {
        case .bound, .temporary: return true
        case .unbound: return false
        }
    }

    var isBound: Bool {
        if case .bound = self { return true }
        return false
    }

    var isTemporary: Bool {
        if case .temporary = self { return true }
        return false
    }

    var code: String? {
        if case .bound(let code) = self { return code }
        return nil
    }
}

enum LiveLinkFailureReason: Equatable {
    case offline
    case ipChanged
    case pairingInvalid
    case certificateMismatch
    case protocolIncompatible
    case network
}

enum LiveLinkConnectionPhase: Equatable {
    case unpaired
    case connecting(name: String, host: String, port: Int, discovering: Bool)
    case connected(peer: LiveLinkConnectedPeer, identity: LiveLinkIdentityBinding)
    case failed(reason: LiveLinkFailureReason, saved: SavedComputer?)
}

struct LiveLinkHelloOutcome: Equatable {
    var archiveId: String?
    var deliver: String?
    var conflict: Bool
    var temporary: Bool
    var temporaryArchiveId: String?
}

/// Pure connection state machine for the two-step LiveLink flow.
struct LiveLinkStateMachine: Equatable {
    private(set) var phase: LiveLinkConnectionPhase = .unpaired
    private(set) var disconnectedDuringTransfer = false

    var isConnected: Bool {
        if case .connected = phase { return true }
        return false
    }

    var isConnecting: Bool {
        if case .connecting = phase { return true }
        return false
    }

    var canTransfer: Bool {
        if case .connected(_, let identity) = phase { return identity.canTransfer }
        return false
    }

    var connectedPeer: LiveLinkConnectedPeer? {
        if case .connected(let peer, _) = phase { return peer }
        return nil
    }

    var identityBinding: LiveLinkIdentityBinding? {
        if case .connected(_, let identity) = phase { return identity }
        return nil
    }

    mutating func onAppear(saved: SavedComputer?) {
        disconnectedDuringTransfer = false
        switch phase {
        case .connected, .connecting:
            return
        case .unpaired, .failed:
            if let saved {
                phase = .connecting(name: saved.name, host: saved.host, port: saved.port, discovering: false)
            } else {
                phase = .unpaired
            }
        }
    }

    mutating func startConnecting(name: String, host: String, port: Int) {
        disconnectedDuringTransfer = false
        phase = .connecting(name: name.isEmpty ? host : name, host: host, port: port, discovering: false)
    }

    mutating func beginDiscovery(name: String, host: String, port: Int) {
        phase = .connecting(name: name.isEmpty ? host : name, host: host, port: port, discovering: true)
    }

    mutating func discoverySucceeded(name: String, host: String, port: Int) {
        phase = .connecting(name: name.isEmpty ? host : name, host: host, port: port, discovering: false)
    }

    mutating func discoveryFailed(saved: SavedComputer?) {
        phase = .failed(reason: .ipChanged, saved: saved)
    }

    mutating func handshakeSucceeded(peer: LiveLinkConnectedPeer, hello: LiveLinkHelloOutcome, localCode: String?) {
        disconnectedDuringTransfer = false
        let resolvedCode = Self.displayCode(hello.archiveId) ?? Self.displayCode(localCode)
        if !hello.temporary && !hello.conflict, let resolvedCode {
            phase = .connected(peer: peer, identity: .bound(code: resolvedCode))
        } else {
            // Preserve temporary opt-in if already in temporary mode for the same peer.
            if case .connected(let prevPeer, .temporary(_, _)) = phase, prevPeer.fingerprint == peer.fingerprint {
                phase = .connected(peer: peer, identity: .temporary(temporaryArchiveId: hello.temporaryArchiveId, conflict: hello.conflict))
            } else {
                phase = .connected(peer: peer, identity: .unbound(conflict: hello.conflict, temporaryArchiveId: hello.temporaryArchiveId))
            }
        }
    }

    mutating func handshakeFailed(reason: LiveLinkFailureReason, saved: SavedComputer?) {
        phase = .failed(reason: reason, saved: saved)
    }

    mutating func continueAsTemporary() {
        guard case .connected(let peer, .unbound(let conflict, let tempId)) = phase else { return }
        phase = .connected(peer: peer, identity: .temporary(temporaryArchiveId: tempId, conflict: conflict))
    }

    mutating func identityBound(code: String) {
        guard case .connected(let peer, _) = phase else { return }
        let cleaned = Self.displayCode(code) ?? code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        phase = .connected(peer: peer, identity: .bound(code: cleaned))
    }

    mutating func transferDisconnected(reason: LiveLinkFailureReason, saved: SavedComputer?) {
        disconnectedDuringTransfer = true
        phase = .failed(reason: reason, saved: saved)
    }

    mutating func disconnect() {
        disconnectedDuringTransfer = false
        phase = .unpaired
    }

    mutating func retry(saved: SavedComputer?) {
        disconnectedDuringTransfer = false
        if let saved {
            phase = .connecting(name: saved.name, host: saved.host, port: saved.port, discovering: false)
        } else {
            phase = .unpaired
        }
    }

    static func displayCode(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("temp:") { return nil }
        if trimmed.lowercased().hasPrefix("android:") {
            trimmed = String(trimmed.dropFirst("android:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed.isEmpty ? nil : trimmed
    }
}
