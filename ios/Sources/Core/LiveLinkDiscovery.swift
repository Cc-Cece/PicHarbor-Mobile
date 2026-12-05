import Foundation
import Network

struct LiveLinkDiscoveryMatch: Equatable {
    var host: String
    var port: Int
    var fingerprint: String
    var name: String
}

enum LiveLinkDiscoveryParser {
    static let serviceType = "_picharbor._tcp"
    static let serviceDomain = "local."

    static func match(txt: [String: String], expectedFingerprint: String, host: String, port: Int) -> LiveLinkDiscoveryMatch? {
        let expected = expectedFingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard LiveLinkCheck.isHex(expected, count: 64) else { return nil }
        let fp = (txt["fp"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard fp == expected else { return nil }
        if let version = txt["v"], !version.isEmpty, version != "1" { return nil }
        let cleanedHost = cleanIPv4(host)
        guard LiveLinkCheck.isIPv4(cleanedHost), (1...65535).contains(port) else { return nil }
        let rawName = (txt["name"] ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = rawName.isEmpty ? cleanedHost : String(rawName.prefix(120))
        return LiveLinkDiscoveryMatch(host: cleanedHost, port: port, fingerprint: fp, name: name)
    }

    static func cleanIPv4(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let percent = trimmed.firstIndex(of: "%") {
            return String(trimmed[..<percent])
        }
        return trimmed
    }
}

/// Discovers a paired PicHarbor desktop over Bonjour (`_picharbor._tcp.local`) by certificate fingerprint.
enum LiveLinkBonjourDiscovery {
    static func find(expectedFingerprint: String, timeout: TimeInterval = 4.0) async -> LiveLinkDiscoveryMatch? {
        let expected = expectedFingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard LiveLinkCheck.isHex(expected, count: 64) else { return nil }

        let state = DiscoveryBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<LiveLinkDiscoveryMatch?, Never>) in
                let queue = DispatchQueue(label: "com.cccece.picharbor.livelink.bonjour")
                let params = NWParameters()
                params.includePeerToPeer = false
                let browser = NWBrowser(
                    for: .bonjourWithTXTRecord(type: LiveLinkDiscoveryParser.serviceType, domain: LiveLinkDiscoveryParser.serviceDomain),
                    using: params
                )
                state.attach(browser: browser, continuation: continuation)

                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    state.finish(nil)
                }
                state.attach(timer: timer)

                browser.stateUpdateHandler = { newState in
                    if case .failed = newState {
                        state.finish(nil)
                    }
                }

                browser.browseResultsChangedHandler = { results, _ in
                    for result in results {
                        guard case .bonjour(let txtRecord) = result.metadata else { continue }
                        let dict = txtRecord.dictionary
                        let fp = (dict["fp"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        guard fp == expected else { continue }
                        if state.beginResolve(result.endpoint) {
                            resolveEndpoint(result.endpoint, txt: dict, expectedFingerprint: expected, queue: queue, state: state)
                        }
                    }
                }

                timer.resume()
                browser.start(queue: queue)
            }
        } onCancel: {
            state.finish(nil)
        }
    }

    private static func resolveEndpoint(
        _ endpoint: NWEndpoint,
        txt: [String: String],
        expectedFingerprint: String,
        queue: DispatchQueue,
        state: DiscoveryBox
    ) {
        let tcpParams = NWParameters.tcp
        if let ipOptions = tcpParams.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: tcpParams)
        state.track(connection: connection)
        connection.stateUpdateHandler = { connState in
            switch connState {
            case .ready:
                if let remote = connection.currentPath?.remoteEndpoint,
                   case .hostPort(let host, let port) = remote {
                    let hostString: String
                    switch host {
                    case .ipv4(let addr): hostString = "\(addr)"
                    case .name(let name, _): hostString = name
                    default: hostString = ""
                    }
                    if let match = LiveLinkDiscoveryParser.match(
                        txt: txt,
                        expectedFingerprint: expectedFingerprint,
                        host: hostString,
                        port: Int(port.rawValue)
                    ) {
                        connection.cancel()
                        state.finish(match)
                        return
                    }
                }
                connection.cancel()
            case .failed, .cancelled:
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }
}

private final class DiscoveryBox: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var continuation: CheckedContinuation<LiveLinkDiscoveryMatch?, Never>?
    private var browser: NWBrowser?
    private var timer: DispatchSourceTimer?
    private var connections: [NWConnection] = []
    private var resolvingEndpoints: Set<String> = []

    func attach(browser: NWBrowser, continuation: CheckedContinuation<LiveLinkDiscoveryMatch?, Never>) {
        lock.withLock {
            self.browser = browser
            self.continuation = continuation
        }
    }

    func attach(timer: DispatchSourceTimer) {
        lock.withLock { self.timer = timer }
    }

    func beginResolve(_ endpoint: NWEndpoint) -> Bool {
        let key = endpoint.debugDescription
        return lock.withLock {
            guard !finished, !resolvingEndpoints.contains(key) else { return false }
            resolvingEndpoints.insert(key)
            return true
        }
    }

    func track(connection: NWConnection) {
        let shouldCancel = lock.withLock { () -> Bool in
            if finished { return true }
            connections.append(connection)
            return false
        }
        if shouldCancel { connection.cancel() }
    }

    func finish(_ match: LiveLinkDiscoveryMatch?) {
        let cleanup: (CheckedContinuation<LiveLinkDiscoveryMatch?, Never>?, NWBrowser?, DispatchSourceTimer?, [NWConnection]) = lock.withLock {
            guard !finished else { return (nil, nil, nil, []) }
            finished = true
            let c = continuation; continuation = nil
            let b = browser; browser = nil
            let t = timer; timer = nil
            let conns = connections; connections = []
            return (c, b, t, conns)
        }
        cleanup.2?.cancel()
        cleanup.1?.cancel()
        cleanup.3.forEach { $0.cancel() }
        cleanup.0?.resume(returning: match)
    }
}
