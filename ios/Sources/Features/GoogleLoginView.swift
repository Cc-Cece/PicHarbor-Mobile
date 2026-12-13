import SwiftUI
import WebKit

enum GoogleLoginWebViewProxySupport {
    static var isSupported: Bool {
        if #available(iOS 17.0, *) { return true }
        return false
    }
}

enum GoogleLoginProxyState: Equatable {
    case preparing
    case proxiedOfficial(port: Int)
    case proxiedUser(port: Int)
    case directDisabled
    case directProxyFailed
    case directUnsupported

    var port: Int? {
        switch self {
        case .proxiedOfficial(let port), .proxiedUser(let port):
            return port > 0 ? port : nil
        default:
            return nil
        }
    }

    var isWarning: Bool {
        self == .directProxyFailed || self == .directUnsupported
    }

    var isProxied: Bool {
        if case .proxiedOfficial = self { return true }
        if case .proxiedUser = self { return true }
        return false
    }

    var bannerMessage: String {
        switch self {
        case .preparing:
            return ""
        case .proxiedOfficial:
            return L10n.text("当前登录已通过官方内置节点连接")
        case .proxiedUser:
            return L10n.text("当前登录已通过已启用的代理连接")
        case .directDisabled:
            return L10n.text("当前未启用代理，正在直连 Google；若无法加载，请先启用官方节点或代理配置。")
        case .directProxyFailed:
            return L10n.text("代理节点当前不可用，已尝试直连 Google；若无法访问，请检查节点设置后重试。")
        case .directUnsupported:
            return L10n.text("当前 iOS 版本低于 17，登录页面暂不支持内置代理，已尝试直连 Google；若无法加载，请升级系统或使用系统代理。")
        }
    }

    static func resolve(
        enabled: Bool,
        officialManaged: Bool,
        supportsWebViewProxy: Bool,
        routePort: Int?,
        failed: Bool
    ) -> GoogleLoginProxyState {
        guard enabled else { return .directDisabled }
        if failed { return .directProxyFailed }
        guard let routePort, routePort > 0 else { return .directDisabled }
        guard supportsWebViewProxy else { return .directUnsupported }
        return officialManaged ? .proxiedOfficial(port: routePort) : .proxiedUser(port: routePort)
    }
}

struct GoogleLoginView: View {
    @ObservedObject private var language = LanguagePreferences.shared
    var token: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error = ""
    @State private var loading = true
    @State private var attempt = UUID()
    @State private var preparing = true
    @State private var proxyState: GoogleLoginProxyState = .preparing
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text(L10n.text("在 Google 页面完成登录；凭据仅保存于本机钥匙串。"))
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal).padding(.top, 10).padding(.bottom, 6)
                if !proxyState.bannerMessage.isEmpty {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: proxyState.isWarning ? "exclamationmark.triangle" : (proxyState.isProxied ? "checkmark.shield" : "info.circle"))
                            .foregroundStyle(proxyState.isWarning ? .orange : (proxyState.isProxied ? .green : .secondary))
                        Text(proxyState.bannerMessage)
                            .font(.caption)
                            .foregroundStyle(proxyState.isWarning ? .primary : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if proxyState == .directProxyFailed && error.isEmpty {
                            Button(L10n.text("重新加载")) {
                                error = ""; loading = true; attempt = UUID()
                            }
                            .font(.caption)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(proxyState.isWarning ? Color.orange.opacity(0.12) : Color(.secondarySystemBackground))
                }
                if preparing {
                    ProgressView(L10n.text("正在准备代理连接…")).padding()
                } else if loading {
                    ProgressView(L10n.text("正在加载 Google 登录页面…")).padding()
                }
                if !error.isEmpty {
                    VStack {
                        Text(L10n.message(error)).font(.footnote).foregroundStyle(.red)
                        Button(L10n.text("重新加载")) { error = ""; loading = true; attempt = UUID() }
                        Text(L10n.text("也可以取消后导入已有 gpmc 凭据。")).font(.caption).foregroundStyle(.secondary)
                    }.padding()
                }
                if !preparing {
                    GoogleWebView(
                        token: { value in token(value); dismiss() },
                        failed: { error = $0; loading = false },
                        loaded: { loading = false },
                        port: proxyState.port
                    )
                    .id(attempt)
                }
            }
            .navigationTitle(L10n.text("连接 Google")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("取消")) { dismiss() } } }
            .task(id: attempt) {
                preparing = true
                proxyState = .preparing
                let enabled = ProxyManager.shared.preferences.enabled
                let official = ProxyManager.shared.isOfficialManagedActive
                let supported = GoogleLoginWebViewProxySupport.isSupported
                if !enabled {
                    proxyState = GoogleLoginProxyState.resolve(
                        enabled: false,
                        officialManaged: official,
                        supportsWebViewProxy: supported,
                        routePort: nil,
                        failed: false
                    )
                    preparing = false
                    return
                }
                do {
                    let route = try await ProxyManager.shared.route()
                    guard !Task.isCancelled else { return }
                    proxyState = GoogleLoginProxyState.resolve(
                        enabled: true,
                        officialManaged: official,
                        supportsWebViewProxy: supported,
                        routePort: route.0,
                        failed: false
                    )
                } catch {
                    guard !Task.isCancelled else { return }
                    proxyState = GoogleLoginProxyState.resolve(
                        enabled: true,
                        officialManaged: official,
                        supportsWebViewProxy: supported,
                        routePort: nil,
                        failed: true
                    )
                }
                preparing = false
            }
        }
    }
}

private struct GoogleWebView: UIViewRepresentable {
    let token: (String) -> Void
    let failed: (String) -> Void
    let loaded: () -> Void
    var port: Int?
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        if let port, port > 0 {
            if #available(iOS 17.0, *) {
                configuration.websiteDataStore.proxyConfigurations = [ProxyConfigurationForPort.make(port)]
            }
        }
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        context.coordinator.web = web
        web.accessibilityIdentifier = "google.login.web"
        web.load(URLRequest(url: URL(string: "https://accounts.google.com/EmbeddedSetup")!, timeoutInterval: 30))
        context.coordinator.timer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak coordinator = context.coordinator] _ in
            coordinator?.capture()
        }
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.cleanup(webView: uiView)
    }
    final class Coordinator: NSObject, WKNavigationDelegate {
        let parent: GoogleWebView
        weak var web: WKWebView?
        var timer: Timer?
        var finished = false
        init(_ parent: GoogleWebView) { self.parent = parent }
        func cleanup(webView: WKWebView? = nil) {
            timer?.invalidate()
            timer = nil
            finished = true
            let target = webView ?? web
            target?.stopLoading()
            target?.navigationDelegate = nil
            if #available(iOS 17.0, *) {
                target?.configuration.websiteDataStore.proxyConfigurations = []
            }
        }
        func capture() {
            guard !finished else { return }
            web?.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.finished,
                      let cookie = cookies.first(where: {
                          let domain = $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                          return $0.name == "oauth_token" && (domain == "google.com" || domain.hasSuffix(".google.com")) && $0.value.count >= 16 && $0.value.count <= 8192
                      }) else { return }
                self.cleanup()
                self.parent.token(cookie.value)
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            let host = url.host?.lowercased() ?? ""
            let allowed = url.scheme == "https" && (host == "google.com" || host.hasSuffix(".google.com"))
            if url.query?.contains("disallowed_useragent") == true {
                cleanup(webView: webView)
                parent.failed(HarborError("WEB_LOGIN_REJECTED").localizedDescription)
                decisionHandler(.cancel)
                return
            }
            if !allowed && navigationAction.targetFrame?.isMainFrame == true && url.absoluteString != "about:blank" {
                parent.failed(L10n.text("Google 登录跳转暂不受支持。请取消后导入已有凭据，或导出脱敏诊断。"))
            }
            decisionHandler(allowed ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { parent.loaded(); capture() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled {
                parent.failed(L10n.text("Google 页面加载失败，请检查网络后重新打开。"))
            }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.failed(L10n.text("登录页面已停止，请重新加载后继续。"))
        }
    }
}
