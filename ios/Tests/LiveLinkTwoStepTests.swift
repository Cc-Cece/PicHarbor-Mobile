import XCTest
@testable import PicHarbor

final class LiveLinkTwoStepTests: XCTestCase {
    private let sampleFp = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    private lazy var saved = SavedComputer(host: "192.168.1.20", port: 48291, fingerprint: sampleFp, name: "Studio-PC")
    private lazy var peer = LiveLinkConnectedPeer(name: "Studio-PC", host: "192.168.1.20", port: 48291, fingerprint: sampleFp)

    func testUnpairedWhenNoSavedComputer() {
        var sm = LiveLinkStateMachine()
        sm.onAppear(saved: nil)
        XCTAssertEqual(sm.phase, .unpaired)
        XCTAssertFalse(sm.isConnected)
        XCTAssertFalse(sm.canTransfer)
    }

    func testAutoConnectDiscoveryAndBound() {
        var sm = LiveLinkStateMachine()
        sm.onAppear(saved: saved)
        XCTAssertEqual(sm.phase, .connecting(name: "Studio-PC", host: "192.168.1.20", port: 48291, discovering: false))

        sm.beginDiscovery(name: "Studio-PC", host: "192.168.1.20", port: 48291)
        XCTAssertEqual(sm.phase, .connecting(name: "Studio-PC", host: "192.168.1.20", port: 48291, discovering: true))

        sm.discoverySucceeded(name: "Studio-PC", host: "192.168.1.88", port: 48291)
        XCTAssertEqual(sm.phase, .connecting(name: "Studio-PC", host: "192.168.1.88", port: 48291, discovering: false))

        let updatedPeer = LiveLinkConnectedPeer(name: "Studio-PC", host: "192.168.1.88", port: 48291, fingerprint: sampleFp)
        let hello = LiveLinkHelloOutcome(archiveId: "K7M3P9", deliver: nil, conflict: false, temporary: false, temporaryArchiveId: nil)
        sm.handshakeSucceeded(peer: updatedPeer, hello: hello, localCode: "K7M3P9")
        XCTAssertTrue(sm.isConnected)
        XCTAssertTrue(sm.canTransfer)
        XCTAssertEqual(sm.identityBinding, .bound(code: "K7M3P9"))
    }

    func testUnboundToTemporaryToBound() {
        var sm = LiveLinkStateMachine()
        sm.startConnecting(name: "Studio-PC", host: "192.168.1.20", port: 48291)
        let hello = LiveLinkHelloOutcome(archiveId: nil, deliver: nil, conflict: false, temporary: true, temporaryArchiveId: "temp:ios:IPHONE16,2")
        sm.handshakeSucceeded(peer: peer, hello: hello, localCode: nil)
        XCTAssertTrue(sm.isConnected)
        XCTAssertFalse(sm.canTransfer)
        XCTAssertEqual(sm.identityBinding, .unbound(conflict: false, temporaryArchiveId: "temp:ios:IPHONE16,2"))

        sm.continueAsTemporary()
        XCTAssertTrue(sm.canTransfer)
        XCTAssertEqual(sm.identityBinding, .temporary(temporaryArchiveId: "temp:ios:IPHONE16,2", conflict: false))

        sm.identityBound(code: "W9R4X2")
        XCTAssertTrue(sm.canTransfer)
        XCTAssertEqual(sm.identityBinding, .bound(code: "W9R4X2"))
    }

    func testTransferDisconnectReturnsToStepOne() {
        var sm = LiveLinkStateMachine()
        sm.handshakeSucceeded(peer: peer, hello: LiveLinkHelloOutcome(archiveId: "K7M3P9", deliver: nil, conflict: false, temporary: false, temporaryArchiveId: nil), localCode: "K7M3P9")
        sm.transferDisconnected(reason: .offline, saved: saved)
        XCTAssertFalse(sm.isConnected)
        XCTAssertFalse(sm.canTransfer)
        XCTAssertTrue(sm.disconnectedDuringTransfer)
        XCTAssertEqual(sm.phase, .failed(reason: .offline, saved: saved))

        sm.retry(saved: saved)
        XCTAssertFalse(sm.disconnectedDuringTransfer)
        XCTAssertEqual(sm.phase, .connecting(name: "Studio-PC", host: "192.168.1.20", port: 48291, discovering: false))
    }

    func testDeviceCodeDerivation() {
        let code1 = DeviceCodeIdentity.deriveIPhoneCode("c02z1234abcd")
        let code2 = DeviceCodeIdentity.deriveIPhoneCode(" C02Z-1234-ABCD ")
        XCTAssertNotNil(code1)
        XCTAssertEqual(code1, code2)
        XCTAssertTrue(DeviceCodeIdentity.isValidDeviceCode(code1))
        XCTAssertNil(DeviceCodeIdentity.deriveIPhoneCode("12345"))

        let android1 = DeviceCodeIdentity.deriveAndroidCode(model: "Pixel 8 Pro", phoneNumber: "13800138000")
        let android2 = DeviceCodeIdentity.deriveAndroidCode(model: "pixel-8-pro", phoneNumber: "+86 138-0013-8000")
        XCTAssertNotNil(android1)
        XCTAssertEqual(android1, android2)
        XCTAssertTrue(DeviceCodeIdentity.isValidDeviceCode(android1))
    }

    func testDiscoveryParser() {
        let matched = LiveLinkDiscoveryParser.match(
            txt: ["fp": sampleFp, "name": "Yuto-PC", "v": "1"],
            expectedFingerprint: sampleFp.uppercased(),
            host: "192.168.1.99%en0",
            port: 51234
        )
        XCTAssertEqual(matched, LiveLinkDiscoveryMatch(host: "192.168.1.99", port: 51234, fingerprint: sampleFp, name: "Yuto-PC"))
        XCTAssertNil(LiveLinkDiscoveryParser.match(txt: ["fp": String(repeating: "f", count: 64), "v": "1"], expectedFingerprint: sampleFp, host: "192.168.1.99", port: 51234))
    }
}
