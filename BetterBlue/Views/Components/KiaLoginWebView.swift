//
//  KiaLoginWebView.swift
//  BetterBlue
//
//  中国区 Kia 登录：先选方式（验证码/密码/微信），再内嵌官方 UARS Web 登录页。
//  官方登录成功后通过 JS bridge（CommonResult/LoginResult）回传 token bundle，
//  因此必须注入 JS shim 并提供 WKScriptMessageHandler，否则页面"成功但不返回"。
//

import SwiftUI
import WebKit
import BetterBlueKit

/// 统一日志：NSLog 才会进 unified logging（print 不会）
private func KLog(_ msg: String) { NSLog("%@", "[KiaLogin] " + msg) }

struct KiaLoginWebView: View {
    enum Method: String, CaseIterable, Identifiable {
        case sms, password, wechat
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sms: return "验证码登录"
            case .password: return "密码登录"
            case .wechat: return "微信登录"
            }
        }
        var systemImage: String {
            switch self {
            case .sms: return "message.fill"
            case .password: return "lock.fill"
            case .wechat: return "bubble.left.and.bubble.right.fill"
            }
        }
        var subtitle: String {
            switch self {
            case .sms: return "手机号 + 短信验证码"
            case .password: return "Kia 账号 + 密码"
            case .wechat: return "当前版本不可用（需微信开放平台应用身份）"
            }
        }

        /// 微信登录依赖微信开放平台 SDK，且 AppID（wxb158bd581363c75f）
        /// 绑定在官方 App 的包名与签名上，第三方构建无法通过微信侧校验。
        /// UARS 也没有网页版微信登录入口（/join/wechat/loginInit.do 恒 302 系统异常）。
        var isAvailable: Bool { self != .wechat }
    }

    let initialMethod: Method?
    let chinaClient: KiaChinaAPIClient
    var onSuccess: (AuthToken) -> Void
    var onCancel: () -> Void

    @State private var method: Method?
    @State private var loading = true
    @State private var errorText: String?
    @State private var loginUUID = KiaChinaAPIClient.deviceUuid()
    @State private var finished = false

    init(method: Method? = nil,
         chinaClient: KiaChinaAPIClient,
         onSuccess: @escaping (AuthToken) -> Void,
         onCancel: @escaping () -> Void) {
        self.initialMethod = method
        self.chinaClient = chinaClient
        self.onSuccess = onSuccess
        self.onCancel = onCancel
        _method = State(initialValue: method)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let m = method {
                    webViewStage(m)
                } else {
                    methodChooser
                }
            }
            .navigationTitle(method == nil ? "选择登录方式" : "登录（Kia）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                }
                if method != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("返回") { method = nil; errorText = nil; finished = false }
                    }
                }
            }
        }
    }

    private var methodChooser: some View {
        DSList {
            Section {
                ForEach(Method.allCases) { m in
                    Button { select(m) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: m.systemImage)
                                .frame(width: 28)
                                .foregroundStyle(m.isAvailable ? Color.accentColor : Color.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(m.title)
                                        .foregroundStyle(m.isAvailable ? .primary : .secondary)
                                    if !m.isAvailable {
                                        Text("不可用")
                                            .font(.caption2)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Color.secondary.opacity(0.15), in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(m.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if m.isAvailable {
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } footer: {
                Text("登录由 Kia 官方账号系统完成，本应用不会保存你的密码。")
            }
        }
        // 选择页里的错误（如微信不可用）必须在选择页显示，
        // 否则 method 仍为 nil、errorText 无处渲染 —— 表现为"点了没反应"。
        .alert("提示", isPresented: Binding(
            get: { method == nil && errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("知道了", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    private func select(_ m: Method) {
        errorText = nil
        finished = false
        if m == .wechat {
            errorText = """
            微信登录在本版本不可用。

            原因：官方微信登录调用微信开放平台 SDK（AppID wxb158bd581363c75f），\
            该 AppID 绑定在起亚官方 App 的包名与签名上，第三方构建无法通过微信侧校验；\
            Kia 账号系统也没有提供网页版微信登录入口。

            请改用「验证码登录」或「密码登录」，两种方式功能完全一致。
            """
            return
        }
        loading = true
        method = m
    }

    private func webViewStage(_ m: Method) -> some View {
        ZStack {
            KiaWebViewRepresentable(url: startURL(m),
                                    onCode: handleCode,
                                    onBundleJSON: handleBundle,
                                    onHTML: handleHTML,
                                    onLoading: { loading = $0 })
            if loading {
                ProgressView("加载官方登录页…").padding()
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.inset, style: .continuous))
            }
            if let errorText {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
                    Text(errorText).multilineTextAlignment(.center)
                    Button("返回重选") { method = nil; self.errorText = nil }
                }
                .padding(24)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
                .padding(32)
            }
        }
    }

    private func startURL(_ m: Method) -> URL? {
        let uuid = loginUUID
        switch m {
        case .sms:      return chinaClient.smsLoginURL(deviceUuid: uuid)
        case .password: return chinaClient.passwordLoginURL(deviceUuid: uuid)
        case .wechat:   return chinaClient.wechatLoginURL(deviceUuid: uuid)
        }
    }

    /// JS bridge 传来的 bundle JSON（主路径）
    private func handleBundle(_ json: String) {
        guard !finished else { return }
        Task {
            do {
                let token = try await chinaClient.finishFromBundleJSON(json, loginUUID: loginUUID)
                await MainActor.run {
                    finished = true
                    loading = false
                    onSuccess(token)
                }
            } catch {
                KLog("bundle 解析失败: \(error)")
            }
        }
    }

    /// 回调页 HTML 兜底
    private func handleHTML(_ html: String) {
        guard !finished else { return }
        Task {
            do {
                let token = try await chinaClient.finishFromRedirectHTML(html, loginUUID: loginUUID)
                await MainActor.run {
                    finished = true
                    loading = false
                    onSuccess(token)
                }
            } catch {
                KLog("HTML 无 bundle: \(error)")
            }
        }
    }

    /// URL 里的 code 兜底
    private func handleCode(_ code: String) {
        guard !finished else { return }
        Task {
            do {
                let token = try await chinaClient.loginWithWebCode(code, loginUUID: loginUUID)
                await MainActor.run {
                    finished = true
                    loading = false
                    onSuccess(token)
                }
            } catch {
                KLog("code 换 token 失败: \(error)")
            }
        }
    }

    private func isWeChatInstalled() -> Bool {
        guard let url = URL(string: "weixin://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }
}

// MARK: - WKWebView + JS bridge

private struct KiaWebViewRepresentable: UIViewRepresentable {
    let url: URL?
    let onCode: (String) -> Void
    let onBundleJSON: (String) -> Void
    let onHTML: (String) -> Void
    let onLoading: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode, onBundleJSON: onBundleJSON, onHTML: onHTML, onLoading: onLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()

        // 注入官方页面期望的 native bridge（多别名，兼容不同实现）
        let controller = WKUserContentController()
        controller.add(context.coordinator, name: "kiaBridge")

        let shim = """
        (function(){
          if (window.__kiaBridgeInstalled) return;
          window.__kiaBridgeInstalled = true;
          function post(name, arg){
            try { window.webkit.messageHandlers.kiaBridge.postMessage({name:name, payload: arg == null ? "" : String(arg)}); } catch(e){}
          }
          var api = {
            CommonResult: function(s){ post('CommonResult', s); },
            LoginResult: function(s){ post('LoginResult', s); },
            openNativeBrowser: function(u){ post('openNativeBrowser', u); },
            closeWebview: function(){ post('closeWebview',''); },
            RequestLogout: function(){ post('RequestLogout',''); }
          };
          ['AndroidBridge','android','JSBridge','KiaBridge','NATIVE','NativeBridge','AppBridge','uars','UARS'].forEach(function(n){
            if (typeof window[n] === 'undefined') { try { window[n] = api; } catch(e){} }
          });
          try { window.CommonResult = window.CommonResult || api.CommonResult; } catch(e){}
          try { window.LoginResult = window.LoginResult || api.LoginResult; } catch(e){}
          try { window.closeWebview = window.closeWebview || api.closeWebview; } catch(e){}
          // SPA 路由变化也上报，便于识别回调
          try {
            var p = history.pushState;
            history.pushState = function(){ post('pushState', location.href); return p.apply(this, arguments); };
          } catch(e){}
        })();
        """
        controller.addUserScript(WKUserScript(source: shim,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        cfg.userContentController = controller

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        if let url { wv.load(URLRequest(url: url)) }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private let navigationLog = WebNavigationLog()
        func webView(_ web: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if response.isForMainFrame {
                navigationLog.finish(status: (response.response as? HTTPURLResponse)?.statusCode)
            }
            return .allow
        }

        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            navigationLog.finish(failure: "网页加载失败")
            onLoading(false)
        }

        let onCode: (String) -> Void
        let onBundleJSON: (String) -> Void
        let onHTML: (String) -> Void
        let onLoading: (Bool) -> Void

        init(onCode: @escaping (String) -> Void,
             onBundleJSON: @escaping (String) -> Void,
             onHTML: @escaping (String) -> Void,
             onLoading: @escaping (Bool) -> Void) {
            self.onCode = onCode
            self.onBundleJSON = onBundleJSON
            self.onHTML = onHTML
            self.onLoading = onLoading
        }

        // MARK: WKScriptMessageHandler
        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == "kiaBridge",
                  let body = message.body as? [String: Any] else { return }
            let name = (body["name"] as? String) ?? ""
            let payload = (body["payload"] as? String) ?? ""
            KLog("bridge \(name)")
            switch name {
            case "CommonResult", "LoginResult":
                if payload.contains("uarsToken") || payload.contains("ccspToken") {
                    onBundleJSON(payload)
                }
            case "closeWebview":
                // 页面要求关闭：交给上层（成功路径会自行关闭）
                KLog("page requested close")
            default:
                break
            }
        }

        // MARK: WKNavigationDelegate
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            onLoading(true)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onLoading(false)
            let u = webView.url?.absoluteString ?? ""
            KLog("网页加载完成")
            // 兜底：回调页里可能内嵌 bundle
            if u.contains("loginCallback") || u.contains("code=") {
                webView.evaluateJavaScript("document.documentElement.outerHTML") { result, error in
                    if let html = result as? String {
                        self.onHTML(html)
                    } else if let error = error {
                        KLog("evaluateJS error: \(error)")
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            onLoading(false)
            KLog("网页加载失败")
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.allow); return }
            let s = url.absoluteString
            KLog("网页导航")
            // 非 http(s) 的 scheme（如 weixin://）交给系统
            if let scheme = url.scheme?.lowercased(), scheme != "http", scheme != "https", scheme != "about" {
                decisionHandler(.cancel)
                UIApplication.shared.open(url)
                return
            }
            navigationLog.begin(navigationAction)
            if s.contains("loginCallback.do") {
                if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                    let q = comps.queryItems ?? []
                    if let code = q.first(where: { $0.name == "code" })?.value, !code.isEmpty {
                        onCode(code)
                    }
                }
                // 让回调页真正加载（服务端据此下发 cookie / 内嵌 bundle）
                decisionHandler(.allow)
                return
            }
            decisionHandler(.allow)
        }
    }
}

/// WebKit exposes navigation callbacks, not its private subresource transactions.
/// Store only the origin and method. Never retain login callbacks or POST data.
@MainActor
final class WebNavigationLog {
    private var pending: (URLRequest, Date)?

    func begin(_ action: WKNavigationAction) {
        guard action.targetFrame?.isMainFrame == true, let url = action.request.url,
              let scheme = url.scheme, ["https", "http"].contains(scheme), let host = url.host,
              let origin = URL(string: scheme + "://" + host) else { return }
        finish(failure: "导航已替换")
        var request = URLRequest(url: origin)
        request.httpMethod = action.request.httpMethod
        pending = (request, Date())
    }

    func finish(status: Int? = nil, failure: String? = nil) {
        guard let (request, start) = pending else { return }
        pending = nil
        DirectHTTPLog.record(request, account: nil, type: .webNavigation, start: start,
                             status: status, failure: failure)
    }
}
