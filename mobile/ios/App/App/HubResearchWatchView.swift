import SwiftUI
import UIKit
import WebKit
import HubNative

/// A tapped search or page in a chat.
struct HubResearchWatch: Identifiable {
    let id = UUID()
    /// The one page the step was about; a search has several.
    var page: URL?
}

/// The research of a chat, live: the real web page the assistant is on, to
/// scroll and tap in. The phone loads the page itself, so watching costs the
/// research nothing. A touch stays on the page; Follow goes along again.
@MainActor
struct HubResearchWatchView: View {
    let api: HubConversationAPI
    let sessionID: String
    let start: HubResearchWatch
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var browser = HubResearchBrowser()
    @State private var progress: HubResearchProgress?
    @State private var asked = false
    @State private var following = true

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if let progress { status(progress) }
                ZStack {
                    HubResearchPage(browser: browser)
                        .opacity(browser.address == nil ? 0 : 1)
                    if browser.address == nil { waiting }
                }
                .overlay(alignment: .top) { if browser.loading { ProgressView().progressViewStyle(.linear).tint(HubWorkspacePalette.accent) } }
                controls
            }
            .background(Color(uiColor: HubWorkspacePalette.background).ignoresSafeArea())
            .navigationTitle(browser.address?.host.map(Self.plain) ?? String(localized: "Research"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("hub.research.watch.done")
                }
            }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
        .tint(HubWorkspacePalette.accent)
        .onAppear {
            browser.touched = { following = false }
            if let page = start.page, browser.wanted == nil {
                following = false
                browser.show(page)
            }
        }
        .task { await listen() }
        .task(id: following) { await follow() }
    }

    private var waiting: some View {
        VStack(spacing: 12) {
            if asked, progress?.running != true {
                Text("This research is over. Its pages are linked in the answer.").foregroundStyle(.secondary)
            } else if browser.failed, let page = browser.wanted {
                Text("This page did not open.").font(.headline)
                Text(verbatim: page.host.map(Self.plain) ?? "").font(.subheadline).foregroundStyle(.secondary)
                Button("Try again") { browser.show(page) }
                    .font(.body.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("hub.research.watch.again")
            } else {
                ProgressView()
                Text(progress?.question ?? "").font(.headline).lineLimit(4)
                Text("The first page opens in a moment.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func status(_ progress: HubResearchProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if progress.running { ProgressView().controlSize(.small) }
                else { Image(systemName: "checkmark.circle.fill").foregroundStyle(HubWorkspacePalette.accent) }
                Text(progress.text).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            if !progress.pages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(progress.pages.reversed().enumerated()), id: \.offset) { _, page in chip(page) }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder private func chip(_ page: HubResearchProgress.Page) -> some View {
        if let url = page.link {
            let open = url == browser.wanted
            Button {
                following = false
                browser.show(url)
            } label: {
                HStack(spacing: 6) {
                    HubLivePageMark(state: page.state)
                    Text(page.site).lineLimit(1)
                }
                .font(.footnote.weight(open ? .semibold : .regular))
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(open ? HubWorkspacePalette.accent.opacity(0.2) : HubWorkspacePalette.border.opacity(0.09), in: Capsule())
            }
            .buttonStyle(.hub)
            .accessibilityLabel("\(page.title.isEmpty ? page.site : page.title), \(page.note)")
        }
    }

    private var controls: some View {
        HStack(spacing: 4) {
            icon("chevron.left", "Back", enabled: browser.canGoBack) {
                following = false
                browser.view.goBack()
            }
            icon("chevron.right", "Forward", enabled: browser.canGoForward) {
                following = false
                browser.view.goForward()
            }
            Spacer(minLength: 0)
            if progress?.running == true {
                Button { following.toggle() } label: {
                    Label(following ? "Following" : "Follow", systemImage: following ? "dot.radiowaves.left.and.right" : "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(following ? Color.primary : HubWorkspacePalette.onAccent)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .background(following ? HubWorkspacePalette.border.opacity(0.12) : HubWorkspacePalette.accent, in: Capsule())
                }
                .buttonStyle(.hub)
                .accessibilityIdentifier("hub.research.watch.follow")
            }
            Spacer(minLength: 0)
            icon("arrow.clockwise", "Reload", enabled: browser.address != nil) { browser.view.reload() }
            icon("safari", "Open in Safari", enabled: browser.address != nil) { if let url = browser.address { openURL(url) } }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func icon(_ symbol: String, _ label: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 44, height: 44) }
            .buttonStyle(.hub)
            .disabled(!enabled)
            .accessibilityLabel(label)
    }

    private static func plain(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }

    /// HUB answers as soon as something changed.
    private func listen() async {
        var seen: Int?
        while !Task.isCancelled {
            do {
                let next = try await api.researchProgress(sessionID: sessionID, since: seen)
                guard !Task.isCancelled else { return }
                if next != progress { progress = next }
                asked = true
                seen = next?.seq
                if next?.running != true { try await Task.sleep(nanoseconds: 1_500_000_000) }
            } catch {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    /// Several pages are read at once; each one shown stays long enough to see.
    private func follow() async {
        while following, !Task.isCancelled {
            var pause: UInt64 = 300_000_000
            if let url = progress?.current?.link, url != browser.wanted {
                browser.show(url)
                pause = 4_000_000_000
            }
            do { try await Task.sleep(nanoseconds: pause) } catch { return }
        }
    }
}

/// A small browser of its own: it keeps nothing and knows nothing of HUB's sign-in.
@MainActor
final class HubResearchBrowser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let view: WKWebView
    @Published private(set) var address: URL?
    @Published private(set) var loading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    /// The page asked for last could not be loaded.
    @Published private(set) var failed = false
    /// The page asked for last; the site may have sent it elsewhere.
    private(set) var wanted: URL?
    /// The owner scrolled or followed a link.
    var touched: () -> Void = {}

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsInlineMediaPlayback = true
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.scrollView.panGestureRecognizer.addTarget(self, action: #selector(moved))
    }

    func show(_ url: URL) {
        wanted = url
        failed = false
        // iOS loads only secure pages; nearly every site has one.
        var secure = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if secure?.scheme?.lowercased() == "http" { secure?.scheme = "https" }
        view.load(URLRequest(url: secure?.url ?? url, timeoutInterval: 20))
    }

    @objc private func moved(_ pan: UIPanGestureRecognizer) { if pan.state == .began { touched() } }

    private func refresh() {
        address = view.url
        loading = view.isLoading
        canGoBack = view.canGoBack
        canGoForward = view.canGoForward
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
        // No other app is opened by a page.
        guard ["https", "http", "about", "blob", "data"].contains(scheme) else { decisionHandler(.cancel); return }
        if [.linkActivated, .formSubmitted].contains(navigationAction.navigationType) { touched() }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // A link for a new window opens here.
        if navigationAction.navigationType == .linkActivated { webView.load(navigationAction.request) }
        return nil
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { refresh() }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { failed = false; refresh() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { refresh() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { refresh() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // Going on to the next page ends the one before it; that is no failure.
        let reason = error as NSError
        if !(reason.domain == NSURLErrorDomain && reason.code == NSURLErrorCancelled), reason.domain == NSURLErrorDomain { failed = true }
        refresh()
    }
}

private struct HubResearchPage: UIViewRepresentable {
    let browser: HubResearchBrowser
    func makeUIView(context: Context) -> WKWebView { browser.view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

struct HubLivePageMark: View {
    let state: String
    var body: some View {
        Image(systemName: state == "used" ? "checkmark.circle.fill" : state == "reading" ? "book" : state == "skipped" ? "minus.circle" : "circle")
            .foregroundStyle(state == "used" || state == "reading" ? HubWorkspacePalette.accent : HubWorkspacePalette.muted)
            .frame(width: 18)
            .accessibilityHidden(true)
    }
}
