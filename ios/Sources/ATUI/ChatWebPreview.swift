import SwiftUI
import WebKit

// Only the app’s isolated world can remove a stale full-screen loading mask.
let staticPageText = """
(() => {
    const body = document.body;
    for (const el of body.children) {
        if (getComputedStyle(el).position !== 'fixed') continue;
        const rect = el.getBoundingClientRect();
        if (rect.width < innerWidth * .9 || rect.height < innerHeight * .9) continue;
        if (/^(loading|正在加载|加载中)[.…。 ]*$/i.test(el.innerText.trim()) && body.innerText.length > el.innerText.length + 20)
            el.style.setProperty('display','none','important');
    }
    return body.innerText;
})()
"""

// Render a static, offline first viewport. Never run scripts or follow links from an attachment.
@MainActor private final class CoverNavigation: NSObject, WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.absoluteString == "about:blank" && action.navigationType == .other ? .allow : .cancel)
    }
}

#if os(iOS)
typealias ChatCoverImage = UIImage
#else
typealias ChatCoverImage = NSImage
#endif

@MainActor func chatHTMLCover(_ data: Data) async -> ChatCoverImage? {
    guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else { return nil }
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.defaultWebpagePreferences.allowsContentJavaScript = false
    let view = WKWebView(frame: CGRect(x:0,y:0,width:800,height:800),configuration:config)
    let navigation = CoverNavigation()
    view.navigationDelegate = navigation
    defer { view.stopLoading(); withExtendedLifetime(navigation) {} }
    let policy = #"<meta charset="utf-8"><meta name="viewport" content="width=800"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">"#
    view.loadHTMLString(policy + String(decoding:data,as:UTF8.self),baseURL:nil)
    for _ in 0..<60 {
        try? await Task.sleep(for:.milliseconds(50))
        guard !Task.isCancelled else { return nil }
        if !view.isLoading {
            await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in
                view.evaluateJavaScript(staticPageText,in:nil,in:.defaultClient) { _ in done.resume() }
            }
            let options = WKSnapshotConfiguration()
            options.snapshotWidth = 160
            return try? await view.takeSnapshot(configuration:options)
        }
    }
    return nil
}

struct ChatWebLink: Identifiable, Equatable {
    let id: URL
    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["http","https"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty, host != "matrix.to",
              url.user == nil, url.password == nil else { return nil }
        id = url
    }
    var doi: String? {
        let path = id.path(percentEncoded:true)
        guard ["doi.org","dx.doi.org"].contains(id.host?.lowercased() ?? ""),
              path.range(of:#"^/10\.\d{4,9}/.+"#,options:.regularExpression) != nil else { return nil }
        return String(path.dropFirst())
    }
}

struct ChatWebPreview: View {
    let link: ChatWebLink
    let close: () -> Void
    @State private var reload = 0
    @State private var failed = false
    @State private var paper: Paper?

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Image(systemName:"globe")
                Text(link.id.host ?? "").lineLimit(1).truncationMode(.middle)
                Spacer()
                Button { failed = false; reload += 1 } label: {
                    Image(systemName:"arrow.clockwise")
                }.accessibilityLabel("重新加载")
                Link("打开原文",destination:link.id)
                Button(action:close) { Image(systemName:"xmark") }.accessibilityLabel("关闭网页")
            }.buttonStyle(.borderless).font(.callout).padding(14)
            Divider()
            if failed {
                ContentUnavailableView("暂时无法预览",systemImage:"globe",description:Text("请重试或打开原文。"))
            } else if let doi = link.doi {
                if let paper {
                    ScrollView {
                        VStack(alignment:.leading,spacing:12) {
                            Text("论文 · " + paper.publication).font(.caption).foregroundStyle(.secondary)
                            Text(paper.title.first ?? "").font(.title3.bold())
                            Text(paper.authors)
                            Text("DOI " + doi).font(.caption).foregroundStyle(.secondary)
                            Divider()
                            if let summary = paper.summary, !summary.isEmpty {
                                Text("摘要").bold()
                                Text(summary)
                            } else { Text("未提供公开摘要，可打开原文查看。") }
                            Text("来源 · Crossref").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding().textSelection(.enabled)
                    }
                } else { ProgressView("正在加载论文信息…").frame(maxWidth:.infinity,maxHeight:.infinity) }
            } else {
                WebPage(url:link.id,failed:$failed).id(reload)
            }
        }.task(id:reload) {
            guard let doi = link.doi else { return }
            paper = nil
            do {
                let session = URLSession(configuration:.ephemeral)
                defer { session.finishTasksAndInvalidate() }
                guard let url = URL(string:"https://api.crossref.org/works/" + doi) else { throw URLError(.badURL) }
                let (data,response) = try await session.data(from:url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let result = try JSONDecoder().decode(Response.self,from:data).message
                guard result.title.first?.isEmpty == false else { throw URLError(.cannotParseResponse) }
                if !Task.isCancelled { paper = result }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    private struct Response: Decodable { let message: Paper }
    private struct Paper: Decodable {
        struct Author: Decodable { let given, family, name: String? }
        let title: [String]
        let author: [Author]?
        let abstract: String?
        let journal: [String]?
        let published: [String:[[Int]]]?
        enum CodingKeys: String, CodingKey {
            case title,author,abstract,published
            case journal = "container-title"
        }
        var authors: String {
            (author ?? []).map { $0.name ?? [$0.given,$0.family].compactMap{$0}.joined(separator:" ") }.joined(separator:", ")
        }
        var publication: String {
            [journal?.first,published?["date-parts"]?.first?.first.map(String.init)].compactMap{$0}.joined(separator:" · ")
        }
        var summary: String? {
            abstract?.replacingOccurrences(of:"<[^>]+>",with:" ",options:.regularExpression)
                .split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        }
    }
}

private struct WebPage {
    let url: URL
    @Binding var failed: Bool

    final class Coordinator: NSObject, WKNavigationDelegate {
        let failure: () -> Void
        init(_ failure:@escaping () -> Void) { self.failure = failure }
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                     decisionHandler:@escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url.flatMap(ChatWebLink.init) == nil ? .cancel : .allow)
        }
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
            if (error as NSError).code != NSURLErrorCancelled { failure() }
        }
        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {
            if (error as NSError).code != NSURLErrorCancelled { failure() }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator { failed = true } }
    @MainActor func makePage(_ coordinator:Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame:.zero,configuration:config)
        view.navigationDelegate = coordinator
        view.load(URLRequest(url:url))
        return view
    }
}

#if os(macOS)
extension WebPage: NSViewRepresentable {
    func makeNSView(context:Context) -> WKWebView { makePage(context.coordinator) }
    func updateNSView(_ view:WKWebView,context:Context) {}
}
#else
extension WebPage: UIViewRepresentable {
    func makeUIView(context:Context) -> WKWebView { makePage(context.coordinator) }
    func updateUIView(_ view:WKWebView,context:Context) {}
}
#endif
