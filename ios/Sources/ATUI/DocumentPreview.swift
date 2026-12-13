#if os(iOS)
import ATCore
import PDFKit
import SwiftUI
import WebKit

struct PDFPages: View {
    let url: URL
    @State private var view = PDFView()
    @State private var page = 0
    @State private var count: Int?

    var body: some View {
        if count == 0 {
            Text("文档已加密或无法预览。")
        } else {
            PDFCanvas(view:view)
                .onAppear(perform:load)
                .onReceive(NotificationCenter.default.publisher(for:.PDFViewPageChanged,object:view)) { _ in
                    if let current = view.currentPage, let document = view.document { page = document.index(for:current) }
                }
            if let count {
                PageBar(page:page,count:count,move:{ index in
                    if let target = view.document?.page(at:index) { view.go(to:target) }
                },smaller:{ view.zoomOut(nil) },larger:{ view.zoomIn(nil) },fit:{ view.autoScales = true })
            }
        }
    }

    private func load() {
        let document = PDFDocument(url:url)
        view.backgroundColor = UIColor(Color.canvas)
        view.displayMode = .singlePage
        view.document = document
        view.autoScales = true
        count = document?.isLocked == false ? document?.pageCount : 0
    }
}

private struct PDFCanvas: UIViewRepresentable {
    let view: PDFView
    func makeUIView(context: Context) -> PDFView { view }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}

private struct PageBar: View {
    let page, count: Int
    let move: (Int) -> Void
    let smaller, larger, fit: () -> Void
    var body: some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:0) { paging; Spacer(minLength:0); zoom }
            VStack(spacing:0) { paging; zoom }.frame(maxWidth:.infinity)
        }.font(.copy)
    }

    private var paging: some View {
        HStack(spacing:0) {
            control("上一页","chevron.left") { move(page - 1) }.disabled(page == 0)
            Text("\(page + 1) / \(count)").monospacedDigit()
            control("下一页","chevron.right") { move(page + 1) }.disabled(page + 1 >= count)
        }
    }

    private var zoom: some View {
        HStack(spacing:0) {
            control("缩小","minus.magnifyingglass",smaller)
            control("适合页面","arrow.up.left.and.arrow.down.right",fit)
            control("放大","plus.magnifyingglass",larger)
        }
    }

    private func control(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:icon).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }
}

struct SlidesPreview: View {
    let url: URL
    @State private var compatible: FileDownload?
    @State private var attempted = false
    @State private var view: WKWebView?
    @State private var page = 0
    @State private var count: Int?

    var body: some View {
        if count == 0, !attempted, url.pathExtension.lowercased() == "pptx" {
            ProgressView("正在尝试兼容预览…").task {
                let copy = try? await PresentationPreview.compatibleCopy(url)
                guard !Task.isCancelled else { return }
                attempted = true
                if let copy {
                    compatible = copy
                    view = nil
                    page = 0
                    count = nil
                }
            }
        } else if count == 0 {
            QuickPreview(url:url)
        } else {
            SlideCanvas(url:compatible?.url ?? url, view:$view, count:$count)
                .background(Color.canvas)
                .overlay { if count == nil { ProgressView("载入幻灯片…") } }
            if compatible != nil { Text("兼容预览 · 下载和分享保留原件").font(.meta).foregroundStyle(Color.muted) }
            if let count, let scroll = view?.scrollView {
                PageBar(page:page,count:count,move:move,smaller:{
                    scroll.setZoomScale(scroll.zoomScale / 1.4, animated:true)
                },larger:{
                    scroll.setZoomScale(scroll.zoomScale * 1.4, animated:true)
                },fit:{ scroll.setZoomScale(scroll.minimumZoomScale,animated:true) })
            }
        }
    }

    private func move(_ index: Int) {
        guard let view, let count, (0..<count).contains(index) else { return }
        view.evaluateJavaScript(SlideCanvas.show(index),in:nil,in:.defaultClient) { result in
            guard case .success(let value) = result, value as? Int == count else {
                self.count = 0
                return
            }
            page = index
            view.scrollView.setZoomScale(view.scrollView.minimumZoomScale,animated:false)
            view.scrollView.setContentOffset(.zero,animated:false)
        }
    }
}

private struct SlideCanvas: UIViewRepresentable {
    let url: URL
    @Binding var view: WKWebView?
    @Binding var count: Int?

    // WebKit's Office importer currently emits one div.slide per page. Fall back to
    // Quick Look if another OS or presentation format uses different markup.
    static func show(_ index: Int) -> String {
        """
        (() => {
            const pages = document.querySelectorAll('body > div.slide');
            if (!pages.length) return 0;
            const body = document.body;
            body.style.cssText = 'margin:0;min-height:100vh;display:grid;place-items:center;background:transparent';
            for (const node of body.children) {
                if (!node.matches('div.slide')) node.style.display = 'none';
            }
            pages.forEach((slide,i) => slide.style.display = i === \(index) ? '' : 'none');
            const current = pages[\(index)];
            if (current && getComputedStyle(current).backgroundColor === 'rgba(0, 0, 0, 0)') {
                current.style.backgroundColor = 'white';
            }
            return pages.length;
        })()
        """
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let browser = WKWebView(frame:.zero,configuration:config)
        browser.isOpaque = false
        browser.backgroundColor = .clear
        browser.navigationDelegate = context.coordinator
        let rules = #"[{"trigger":{"url-filter":"^https?://.*"},"action":{"type":"block"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier:"LocalPresentation",
                                                               encodedContentRuleList:rules) { [weak browser] list, _ in
            guard let browser, browser.navigationDelegate != nil else { return }
            guard let list else { count = 0; return }
            browser.configuration.userContentController.add(list)
            browser.loadFileURL(url,allowingReadAccessTo:url)
        }
        return browser
    }
    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let canvas: SlideCanvas
        init(_ canvas: SlideCanvas) { self.canvas = canvas }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url == canvas.url && action.navigationType == .other ? .allow : .cancel)
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            view.evaluateJavaScript(SlideCanvas.show(0),in:nil,in:.defaultClient) { [weak self] result in
                guard let self else { return }
                if case .success(let value) = result, let total = value as? Int, total > 0 {
                    canvas.view = view
                    canvas.count = total
                } else { canvas.count = 0 }
            }
        }

        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            canvas.count = 0
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            canvas.count = 0
        }
    }
}
#endif
