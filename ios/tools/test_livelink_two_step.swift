import Foundation

@main
struct LiveLinkTwoStepSmokeTests {
    static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }

    static func main() {
        let fp = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let saved = SavedComputer(host: "192.168.1.20", port: 48291, fingerprint: fp, name: "Studio-PC")
        let peer = LiveLinkConnectedPeer(name: "Studio-PC", host: "192.168.1.20", port: 48291, fingerprint: fp)

        var sm = LiveLinkStateMachine()
        sm.onAppear(saved: nil)
        expect(sm.phase == .unpaired && !sm.canTransfer, "unpaired initial state")

        sm.onAppear(saved: saved)
        expect(sm.phase == .connecting(name: "Studio-PC", host: "192.168.1.20", port: 48291, discovering: false), "auto connect saved")

        sm.beginDiscovery(name: "Studio-PC", host: "192.168.1.20", port: 48291)
        expect(sm.phase == .connecting(name: "Studio-PC", host: "192.168.1.20", port: 48291, discovering: true), "begin discovery")

        sm.discoverySucceeded(name: "Studio-PC", host: "192.168.1.88", port: 48291)
        expect(sm.phase == .connecting(name: "Studio-PC", host: "192.168.1.88", port: 48291, discovering: false), "discovery succeeded")

        sm.handshakeSucceeded(
            peer: peer,
            hello: LiveLinkHelloOutcome(archiveId: nil, deliver: nil, conflict: false, temporary: true, temporaryArchiveId: "temp:ios:IPHONE16,2"),
            localCode: nil
        )
        expect(sm.isConnected && !sm.canTransfer, "unbound cannot transfer yet")

        sm.continueAsTemporary()
        expect(sm.canTransfer && sm.identityBinding?.isTemporary == true, "temporary enables transfer")

        sm.identityBound(code: "K7M3P9")
        expect(sm.canTransfer && sm.identityBinding == .bound(code: "K7M3P9"), "bound switches from temporary to bound")

        sm.transferDisconnected(reason: .offline, saved: saved)
        expect(!sm.isConnected && sm.disconnectedDuringTransfer && sm.phase == .failed(reason: .offline, saved: saved), "transfer disconnect returns to step 1")

        sm.retry(saved: saved)
        expect(!sm.disconnectedDuringTransfer && sm.isConnecting, "retry clears disconnect banner")

        sm.disconnect()
        expect(sm.phase == .unpaired, "disconnect returns to unpaired")

        print("PASS: LiveLink two-step state machine checks passed")
    }
}
