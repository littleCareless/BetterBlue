//
//  KiaNccwWebView.swift
//  车辆关怀（官方 nccw H5）：安全驾驶分数 / 诊断
//  入口 GET /api/v1/nccw/main.do?vin=<uuid>
//

import BetterBlueKit
import SwiftUI
import WebKit

struct KiaNccwWebView: View {
    let vehicle: BBVehicle

    @State private var loading = true
    @State private var errorText: String?
    @State private var request: URLRequest?

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()

            if let request {
                NccwRepresentable(request: request, onLoading: { loading = $0 })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if errorText == nil {
                ProgressView("正在准备车辆关怀…")
            }

            if loading, request != nil {
                VStack { ProgressView("加载车辆关怀…") }
                    .padding(20)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.inset, style: .continuous))
            }

            if let errorText {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(errorText).multilineTextAlignment(.center)
                }.padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Auto Care")
        .navigationBarTitleDisplayMode(.inline)
        .manualCloudRead("车辆关怀") { await prepare() }
    }

    private func prepare() async {
        guard let account = vehicle.account else { errorText = "账号未就绪"; return }
        guard let raw = await account.currentAccessTokenForWeb() else {
            errorText = "登录会话未就绪，请重新登录"; return
        }
        var comps = URLComponents(string: "https://prd.cn-ccapi.kia.com/api/v1/nccw/history.do")!
        comps.queryItems = [
            URLQueryItem(name: "vin", value: vehicle.regId),
            URLQueryItem(name: "bleOpt", value: ""),
        ]
        guard let url = comps.url else { errorText = "URL 无效"; return }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(raw)", forHTTPHeaderField: "Authorization")
        req.setValue("9d5df92a-06ae-435f-b459-8304f2efcc67", forHTTPHeaderField: "ccsp-service-id")
        req.setValue("eea8762c-adfc-4ee4-8d7a-6e2452ddf342", forHTTPHeaderField: "ccsp-application-id")
        req.setValue(ChinaCredentialStore.shared.string(for: .deviceId) ?? "",
                    forHTTPHeaderField: "ccsp-device-id")
        request = req
        loading = true
    }
}

// MARK: - WKWebView

private struct NccwRepresentable: UIViewRepresentable {
    let request: URLRequest
    let onLoading: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onLoading: onLoading) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        // 自适应父容器尺寸
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        wv.translatesAutoresizingMaskIntoConstraints = true
        // 关键：不让 WebKit 自己加安全区内边距（否则内容被顶上/压扁）
        wv.scrollView.contentInset = .zero
        wv.scrollView.scrollIndicatorInsets = .zero
        wv.isOpaque = true
        wv.backgroundColor = .systemBackground
        wv.load(request)
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        // 父容器尺寸变化时，确保 WebView 跟随拉伸
        uiView.frame = uiView.superview?.bounds ?? uiView.frame
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let navigationLog = WebNavigationLog()
        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            navigationLog.begin(action)
            return .allow
        }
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

        let onLoading: (Bool) -> Void
        init(onLoading: @escaping (Bool) -> Void) { self.onLoading = onLoading }

        func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) {
            onLoading(true)
        }

        func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
            onLoading(false)
            // 量一下真实视口高度，便于确认是否占满
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                w.evaluateJavaScript("btoa(unescape(encodeURIComponent((document.body?document.body.innerText:'').slice(0,1500))))") { r, e in
                    NSLog("%@", "[Nccw] text=\(String(describing: r))")
                }
            }
        }

        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) {
            onLoading(false)
            NSLog("%@", "[Nccw] didFail \(e.localizedDescription)")
        }
    }
}

#if DEBUG
/// Renders the authenticated H5 in an isolated store and exports its request shape.
struct NccwHandoffCapture: View {
    let vehicle: BBVehicle?
    @State private var request: URLRequest?
    @State private var status = "正在准备 NCCW 历史页"

    var body: some View {
        VStack {
            Text(status)
            if let request {
                NccwCaptureWebView(request: request) { status = $0 }
            }
        }
        .task {
            guard let vehicle, let account = vehicle.account,
                  let token = await account.currentAccessTokenForWeb(), !token.isEmpty else {
                status = "NCCW 会话不可用"
                return
            }
            let mainPage = ProcessInfo.processInfo.arguments.contains("nccw-main")
            let page = mainPage ? "main.do" : "history.do"
            var url = URLComponents(string: "https://prd.cn-ccapi.kia.com/api/v1/nccw/\(page)")!
            var query: [URLQueryItem] = [
                .init(name: "vin", value: vehicle.regId),
                .init(name: "bleOpt", value: ""),
                .init(name: "localeNm", value: "zh")
            ]
            if !mainPage { query.append(.init(name: "brand", value: "K")) }
            url.queryItems = query
            guard let endpoint = url.url else { return }
            var req = URLRequest(url: endpoint)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("9d5df92a-06ae-435f-b459-8304f2efcc67", forHTTPHeaderField: "ccsp-service-id")
            req.setValue("eea8762c-adfc-4ee4-8d7a-6e2452ddf342", forHTTPHeaderField: "ccsp-application-id")
            if let id = account.deviceId ?? ChinaCredentialStore.shared.string(for: .deviceId) {
                req.setValue(id, forHTTPHeaderField: "ccsp-device-id")
            }
            request = req
        }
    }
}

private struct NccwCaptureWebView: UIViewRepresentable {
    let request: URLRequest
    let onStatus: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onStatus: onStatus) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(
            source: Self.captureScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.load(request)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let navigationLog = WebNavigationLog()
        let onStatus: (String) -> Void
        private var statusCode: Int?

        init(onStatus: @escaping (String) -> Void) { self.onStatus = onStatus }

        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, url.scheme == "https",
                  url.host == "prd.cn-ccapi.kia.com", url.path.hasPrefix("/api/v1/nccw/") else { return .cancel }
            navigationLog.begin(action)
            return .allow
        }

        func webView(_ web: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if response.isForMainFrame {
                statusCode = (response.response as? HTTPURLResponse)?.statusCode
                navigationLog.finish(status: statusCode)
            }
            return .allow
        }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            onStatus("正在记录 NCCW 页面请求")
            Task { @MainActor in
                for _ in 0..<24 {
                    try? await Task.sleep(for: .seconds(5))
                    guard let json = try? await web.evaluateJavaScript("JSON.stringify(window.__nccwContract())") as? String,
                          let contract = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
                        self.onStatus("NCCW 请求结构读取失败")
                        return
                    }
                    var report = contract
                    report["capturedAt"] = ISO8601DateFormatter().string(from: Date())
                    report["httpStatus"] = statusCode
                    let url = URL.documentsDirectory.appendingPathComponent("k5-nccw-contract.json")
                    do {
                        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                        try data.write(to: url, options: .atomic)
                    } catch {
                        self.onStatus("NCCW 请求结构保存失败")
                        return
                    }
                    if let requests = contract["runtimeRequests"] as? [[String: Any]], !requests.isEmpty {
                        self.onStatus("已记录 \(requests.count) 条 NCCW 请求")
                    } else {
                        self.onStatus("等待页面发出诊断或评分请求")
                    }
                }
            }
        }

        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            navigationLog.finish(failure: "网页加载失败")
            onStatus("NCCW 历史页加载失败")
        }
    }

    // Parameter values, request headers and page source never enter the report.
    private static let captureScript = #"""
    (() => {
        const records = [];
        const routes = new Set(["main.do", "history.do", "getDiagnosisResult.do",
            "getSafeDrivingPoint.do", "getSafeDrivingHistory.do", "getPolicy.do"]);
        const keys = iterable => [...new Set([...iterable].filter(k => /^[A-Za-z_][A-Za-z0-9_]{0,39}$/.test(k)))].sort();
        function bodyShape(value) {
            if (!value) return {encoding: "none", keys: [], tokenShape: "absent"};
            let fields;
            let encoding;
            if (value instanceof FormData || value instanceof URLSearchParams) {
                fields = Object.fromEntries(value);
                encoding = value instanceof FormData ? "multipart/form-data" : "application/x-www-form-urlencoded";
            } else if (typeof value === "string" && value.length <= 64000) {
                try {
                    const data = JSON.parse(value);
                    if (data && !Array.isArray(data) && typeof data === "object") {
                        fields = data;
                        encoding = "application/json";
                    }
                } catch (_) {
                    if (/^[^=&\s]+=[^]*$/.test(value)) {
                        fields = Object.fromEntries(new URLSearchParams(value));
                        encoding = "application/x-www-form-urlencoded";
                    }
                }
            }
            if (!fields) return {encoding: "unknown", keys: [], tokenShape: "unknown"};
            const token = fields.token;
            let tokenShape = "absent";
            if (typeof token === "string" && token) {
                const bare = token.replace(/^Bearer\s+/i, "");
                const jwt = /^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+){2}$/.test(bare);
                tokenShape = (bare === token ? "bare-" : "bearer-") + (jwt ? "jwt" : "opaque");
            } else if (Object.hasOwn(fields, "token")) {
                tokenShape = "empty";
            }
            return {encoding, keys: keys(Object.keys(fields)), tokenShape};
        }
        function record(kind, method, input, body) {
            try {
                const u = new URL(input, document.baseURI);
                const route = u.pathname.split("/").pop();
                if (u.origin !== location.origin || !routes.has(route) || records.length >= 50) return;
                const verb = String(method || "GET").toUpperCase();
                if (verb !== "GET" && verb !== "POST") return;
                const shape = bodyShape(body);
                const entry = {kind, method: verb, route, queryKeys: keys(u.searchParams.keys()),
                    bodyKeys: shape.keys, bodyEncoding: shape.encoding, tokenShape: shape.tokenShape};
                if (!records.some(item => JSON.stringify(item) === JSON.stringify(entry))) records.push(entry);
            } catch (_) {}
        }
        const fetchOriginal = window.fetch;
        if (fetchOriginal) window.fetch = function(input, init) {
            record("fetch", init?.method || input?.method, input?.url || input, init?.body);
            return fetchOriginal.apply(this, arguments);
        };
        const opened = new WeakMap();
        const openOriginal = XMLHttpRequest.prototype.open;
        const sendOriginal = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function(method, url) {
            opened.set(this, [method, url]);
            return openOriginal.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function(body) {
            const request = opened.get(this);
            if (request) record("xhr", request[0], request[1], body);
            return sendOriginal.apply(this, arguments);
        };
        window.__nccwContract = function() {
            const inline = [...document.scripts].filter(s => !s.src).map(s => s.textContent || "");
            const forms = [...document.forms].map(form => {
                try {
                    const u = new URL(form.getAttribute("action") || location.href, location.href);
                    const route = u.pathname.split("/").pop();
                    if (u.origin !== location.origin || !routes.has(route)) return null;
                    return {route, method: form.method.toUpperCase(), fieldNames: keys([...form.elements].map(el => el.name))};
                } catch (_) { return null; }
            }).filter(Boolean);
            // Keep syntax and identifiers for following references such as data: params.
            // Allow only structural literals and known field/route names.
            const safeLiterals = new Set([...routes, "GET", "POST", "json", "application/json",
                "application/x-www-form-urlencoded", "Authorization", "vin", "bleOpt", "brand",
                "carId", "localeNm", "startDate", "endDate", "period", "year", "month", "day"]);
            function safeStructure(text) {
                const tokens = text.match(/\/\*[\s\S]*?\*\/|\/\/[^\r\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`|[A-Za-z_$][A-Za-z0-9_$]*|\d+|[^\sA-Za-z0-9_$"'`]|\s+/g) || [];
                return tokens.map(token => {
                    if (/^\/\*|^\/\//.test(token)) return "";
                    if (/^["'`]/.test(token)) {
                        return safeLiterals.has(token.slice(1, -1)) || ["get", "post", "JSON"].includes(token.slice(1, -1)) ? token : '"<value>"';
                    }
                    if (/^\d+$/.test(token)) return token.length <= 2 ? token : "<number>";
                    if (/^[A-Za-z_$][A-Za-z0-9_$]*$/.test(token) &&
                        (token.length > 32 || /\d{5,}/.test(token))) return "<identifier>";
                    return token;
                }).join("");
            }
            const staticCalls = [];
            for (const route of routes) for (const script of inline) {
                const pos = script.indexOf(route);
                if (pos < 0) continue;
                const context = script.slice(Math.max(0, pos - 140), pos + 460);
                const callOpening = script.lastIndexOf("$.ajax(", pos);
                const start = callOpening >= 0 && pos - callOpening < 500 ? callOpening : pos;
                const nextHandler = script.indexOf("success", pos);
                const end = nextHandler > pos && nextHandler - pos < 500 ? nextHandler : pos + 260;
                // Start at a token boundary so a truncated string value cannot be emitted.
                const expression = script.slice(start, end).split(/\r?\n/).slice(0, 14).join("\n");
                const methods = [...context.matchAll(/(?:type|method)\s*:\s*["'](GET|POST)["']/gi)].map(x => x[1].toUpperCase());
                const queryKeys = [...context.matchAll(/[?&]([A-Za-z][A-Za-z0-9_]{0,39})=/g)].map(x => x[1]);
                const dataBlock = context.match(/(?:data|params)\s*:\s*\{([^{}]{0,320})\}/);
                const dataKeys = dataBlock
                    ? [...dataBlock[1].matchAll(/(?:^|,)\s*["']?([A-Za-z][A-Za-z0-9_]{0,39})["']?\s*:/g)].map(x => x[1]) : [];
                const fields = [...context.matchAll(/(?:append|set)\(\s*["']([A-Za-z][A-Za-z0-9_]{0,39})["']/g)].map(x => x[1]);
                const prelude = script.slice(Math.max(0, start - 2400), start);
                const assignments = [...prelude.matchAll(/\bdata\s*=\s*\{([^{}]{0,1000})\}/g)];
                const objectText = assignments.at(-1)?.[1] || "";
                const assignedObjectKeys = [...objectText.matchAll(/(?:^|,)\s*["']?([A-Za-z][A-Za-z0-9_]{0,39})["']?\s*:/g)].map(x => x[1]);
                const lastAssignment = assignments.at(-1);
                const mutations = prelude.slice(lastAssignment ? lastAssignment.index : -800);
                const assignedPropertyKeys = [...mutations.matchAll(/\bdata(?:\.([A-Za-z][A-Za-z0-9_]{0,39})|\[["']([A-Za-z][A-Za-z0-9_]{0,39})["']\])\s*=/g)]
                    .map(x => x[1] || x[2]);
                staticCalls.push({route, nearbyMethods: keys(methods), nearbyQueryKeys: keys(queryKeys),
                    nearbyDataKeys: keys([...dataKeys, ...fields]),
                    precedingDataAssignmentKeys: keys([...assignedObjectKeys, ...assignedPropertyKeys]),
                    requestExpressions: [...expression.matchAll(/\b(?:type|method|contentType|dataType|data|params|headers|async|processData)\s*:\s*(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[A-Za-z_$][A-Za-z0-9_$.]*(?:\([^;\n{}]{0,150}\))?)/g)]
                        .map(match => safeStructure(match[0])),
                    usesFormSerialization: /\.serialize(?:Array)?\s*\(/.test(context)});
            }
            return {page: location.pathname.split("/").pop(), runtimeRequests: records, forms,
                inlineScriptCount: inline.length, externalScriptCount: document.scripts.length - inline.length, staticCalls};
        };
    })();
    """#
}
#endif
