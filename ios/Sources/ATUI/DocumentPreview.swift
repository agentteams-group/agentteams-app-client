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
            // Reserve both digit columns so paging never moves the next button.
            Text("\(count) / \(count)").hidden()
                .overlay { Text("\(page + 1) / \(count)") }
                .monospacedDigit()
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
    @Environment(\.verticalSizeClass) private var heightClass
    let url: URL
    @State private var compatible: FileDownload?
    @State private var attempted = false
    @State private var view: WKWebView?
    @State private var overlappingText = ""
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
            let wide = heightClass == .compact
            let layout = wide ? AnyLayout(HStackLayout(spacing:0)) : AnyLayout(VStackLayout(alignment:.leading,spacing:6))
            layout {
                SlideCanvas(url:compatible?.url ?? url, view:$view, count:$count, overlappingText:$overlappingText)
                    .background(Color.canvas)
                    .overlay { if count == nil { ProgressView("载入幻灯片…") } }
                if wide {
                    if let count, count > 1 {
                        SlideIndex(page:page,count:count,move:move)
                    }
                } else {
                    controls
                }
            }.toolbar {
                if wide, let count, let scroll = view?.scrollView {
                    ToolbarItemGroup(placement:.topBarLeading) {
                        Menu {
                            Button("放大",systemImage:"plus.magnifyingglass") { zoom(scroll,by:1.4) }
                            Button("缩小",systemImage:"minus.magnifyingglass") { zoom(scroll,by:1 / 1.4) }
                            Button("适合页面",systemImage:"arrow.up.left.and.arrow.down.right") { fit(scroll) }
                            if compatible != nil { Text("兼容预览 · 下载和分享保留原件") }
                        } label: {
                            Text("\(page + 1) / \(count)").font(.copy.monospacedDigit()).lineLimit(1)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        }.accessibilityLabel("缩放，第 \(page + 1) 页，共 \(count) 页")
                        if !overlappingText.isEmpty { textLink.labelStyle(.iconOnly) }
                    }
                }
            }
        }
    }

    private var textLink: some View {
        NavigationLink {
            ScrollView {
                Text(verbatim:overlappingText).font(.callout).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(14)
                    .accessibilityIdentifier("slide.text")
            }.detailBar("第 \(page + 1) 页文字")
        } label: {
            Label("文字重叠 · 查看本页文字",systemImage:"doc.plaintext")
        }.accessibilityLabel("查看本页文字")
    }

    private var controls: some View {
        VStack(alignment:.leading,spacing:6) {
            if !overlappingText.isEmpty {
                textLink.font(.meta).frame(minHeight:44).contentShape(Rectangle())
            } else if compatible != nil {
                Text("兼容预览 · 下载和分享保留原件").font(.meta).foregroundStyle(Color.muted)
            }
            if let count, let scroll = view?.scrollView {
                PageBar(page:page,count:count,move:move,smaller:{ zoom(scroll,by:1 / 1.4) },
                        larger:{ zoom(scroll,by:1.4) },fit:{ fit(scroll) })
            }
        }
    }

    private func zoom(_ scroll: UIScrollView, by factor: CGFloat) {
        scroll.setZoomScale(scroll.zoomScale * factor,animated:true)
    }

    private func fit(_ scroll: UIScrollView) {
        scroll.setZoomScale(scroll.minimumZoomScale,animated:true)
    }

    private func move(_ index: Int) {
        guard let view, let count, (0..<count).contains(index) else { return }
        view.evaluateJavaScript(SlideCanvas.show(index),in:nil,in:.defaultClient) { result in
            guard case .success(let info as [String:Any]) = result, info["count"] as? Int == count else {
                self.count = 0
                return
            }
            overlappingText = info["text"] as? String ?? ""
            page = index
            view.scrollView.setZoomScale(view.scrollView.minimumZoomScale,animated:false)
            view.scrollView.setContentOffset(.zero,animated:false)
        }
    }
}

private struct SlideIndex: View {
    let page, count: Int
    let move: (Int) -> Void
    @GestureState private var hovering: Int?

    var body: some View {
        GeometryReader { proxy in
            let step = min(20,proxy.size.height / CGFloat(count))
            if step >= 10 {
                VStack(spacing:0) {
                    ForEach(0..<count,id:\.self) { index in
                        dot(index).frame(width:44,height:step)
                            .overlay(alignment:.leading) {
                                if hovering == index {
                                    Text("\(index + 1)").font(.copy.monospacedDigit()).foregroundStyle(Color.surface)
                                        .padding(.horizontal,8).padding(.vertical,4).background(Color.ink,in:Capsule())
                                        .fixedSize().offset(x:-30)
                                }
                            }
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0)
                    .updating($hovering) { value, state, _ in state = index(value.location.y,step) }
                    .onEnded { move(index($0.location.y,step)) })
                .accessibilityElement(children:.ignore)
                .accessibilityIdentifier("slides.index")
                .accessibilityLabel("\(page + 1) / \(count)")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: move(page + 1)
                    case .decrement: move(page - 1)
                    @unknown default: break
                    }
                }
                .frame(maxHeight:.infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(0..<count,id:\.self) { index in
                                Button { move(index) } label: {
                                    dot(index).frame(width:44,height:22).contentShape(Rectangle())
                                }.accessibilityLabel("第 \(index + 1) 页")
                                    .accessibilityAddTraits(index == page ? .isSelected : [])
                                    .id(index)
                            }
                        }
                    }.onAppear { reader.scrollTo(page,anchor:.center) }
                }
            }
        }.frame(width:44)
    }

    private func index(_ y: CGFloat, _ step: CGFloat) -> Int {
        min(count - 1,max(0,Int(y / step)))
    }

    private func dot(_ index: Int) -> some View {
        let selected = index == (hovering ?? page)
        let diameter: CGFloat = selected ? 8 : 4
        return Circle().fill(selected ? Color.ink : Color.muted.opacity(0.48))
            .frame(width:diameter,height:diameter)
    }
}

// Release the WebKit importer as soon as the first frame has been captured.
struct SlideCover: View {
    let file: FileDownload
    let finish: (UIImage?) -> Void
    @State private var view: WKWebView?
    @State private var pages: Int?
    @State private var compatible: FileDownload?

    var body: some View {
        SlideCanvas(url:compatible?.url ?? file.url,view:$view,count:$pages,overlappingText:.constant(""))
            .id(compatible?.url ?? file.url)
            .allowsHitTesting(false)
            .task(id:pages) {
                guard let pages else { return }
                if pages == 0, compatible == nil,
                   let copy = try? await PresentationPreview.compatibleCopy(file.url) {
                    guard !Task.isCancelled else { return }
                    view = nil
                    self.pages = nil
                    compatible = copy
                    return
                }
                guard pages > 0, let view else { finish(nil); return }
                // Wait for the importer to paint embedded images after fitting the page.
                do { try await Task.sleep(for:.milliseconds(350)) } catch { return }
                let config = WKPDFConfiguration()
                // Office documents can use a layout viewport wider than the WebView.
                config.rect = CGRect(origin:.zero,size:view.scrollView.contentSize)
                let data = try? await view.pdf(configuration:config)
                let image = data.flatMap { PDFDocument(data:$0)?.page(at:0)?.thumbnail(of:CGSize(width:240,height:135),for:.cropBox) }
                if !Task.isCancelled { finish(image) }
            }
    }
}

private struct SlideCanvas: UIViewRepresentable {
    let url: URL
    @Binding var view: WKWebView?
    @Binding var count: Int?
    @Binding var overlappingText: String

    // WebKit's Office importer currently emits one div.slide per page. Fall back to
    // Quick Look if another OS or presentation format uses different markup.
    static func show(_ index: Int) -> String {
        """
        (() => {
            const pages = document.querySelectorAll('body > div.slide');
            if (!pages.length) return 0;
            let viewport = document.querySelector('meta[name=viewport]');
            if (!viewport) {
                viewport = document.createElement('meta');
                viewport.name = 'viewport';
                document.head.appendChild(viewport);
            }
            viewport.content = 'width=device-width,initial-scale=1,minimum-scale=1,maximum-scale=5';
            const body = document.body;
            body.style.cssText = 'margin:0;width:100vw;height:100vh;overflow:clip;display:grid;grid-template:100% / 100%;place-items:center;background:transparent';
            for (const node of body.children) {
                if (!node.matches('div.slide')) node.style.display = 'none';
            }
            pages.forEach((slide,i) => slide.style.display = i === \(index) ? '' : 'none');
            const current = pages[\(index)];
            if (!current) return 0;
            // The importer sizes pages for their paper dimensions, even after rotation.
            current.style.cssText += ';position:absolute;left:50%;top:50%;margin:0;transform-origin:center center';
            const fit = () => {
                const scale = Math.min(body.clientWidth / current.offsetWidth, body.clientHeight / current.offsetHeight);
                if (Number.isFinite(scale) && scale > 0) current.style.transform = 'translate(-50%,-50%) scale(' + scale + ')';
            };
            window.onresize = fit;
            requestAnimationFrame(fit);
            fit();
            current.style.willChange = 'transform';
            if (getComputedStyle(current).backgroundColor === 'rgba(0, 0, 0, 0)') {
                current.style.backgroundColor = 'white';
            }
            const frames = new Set();
            let overlap = false;
            for (const box of current.children) {
                const text = box.firstElementChild;
                if (!text || !text.querySelector('p') || !box.clientHeight) continue;
                if (text.textContent.trim()) {
                    const frame = [box.offsetLeft,box.offsetTop,box.clientWidth,box.clientHeight].join(',');
                    if (frames.has(frame)) overlap = true;
                    frames.add(frame);
                }
                if (text.scrollHeight > box.clientHeight && !text.style.transform) {
                    text.style.transformOrigin = 'top left';
                    text.style.transform = 'scale(' + (box.clientHeight / text.scrollHeight) + ')';
                }
            }
            return {count: pages.length, text: overlap ? current.innerText : ''};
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
                if case .success(let info as [String:Any]) = result, let total = info["count"] as? Int, total > 0 {
                    canvas.view = view
                    canvas.overlappingText = info["text"] as? String ?? ""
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
