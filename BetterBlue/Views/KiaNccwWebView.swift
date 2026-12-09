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
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }

            if let errorText {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(errorText).multilineTextAlignment(.center)
                }.padding()
            }
        }
        // 让 WebView 真正占满整屏（含底部安全区），避免被父容器压成半屏
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle("Auto Care")
        .navigationBarTitleDisplayMode(.inline)
        .task { await prepare() }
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
        wv.scrollView.contentInsetAdjustmentBehavior = .never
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
