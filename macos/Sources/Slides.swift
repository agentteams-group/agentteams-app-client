import SwiftUI
import WebKit

// Keep each Quick Look conversion and its images in a private directory for the sheet's lifetime.
final class OfficePreview {
    private let folder:URL
    let url:URL
    let original: URL

    init(_ bytes:Data,type:String,name:String? = nil) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        do {
            guard ["ppt","pptx","docx","xlsx"].contains(type) else { throw CocoaError(.fileReadUnknown) }
            let filename = name.flatMap { WorkFile.safePath($0)?.count == 1 ? $0 : nil } ?? "preview." + type
            let original = root.appending(path:filename)
            try bytes.write(to:original)
            if ["ppt","pptx"].contains(type) {
                do { url = try await Self.slides(original,in:root) }
                catch CocoaError.fileReadCorruptFile {
                    guard let copy = try? await PresentationPreview.compatibleCopy(original) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let retry = root.appending(path:"compatible.pptx")
                    try withExtendedLifetime(copy) { try FileManager.default.copyItem(at:copy.url,to:retry) }
                    url = try await Self.slides(retry,in:root)
                }
            } else { url = original }
            self.original = original
            folder = root
        } catch {
            try? FileManager.default.removeItem(at:root)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at:folder) }

    private static func slides(_ file:URL,in root:URL) async throws -> URL {
        let process = Process()
        process.executableURL = URL(filePath:"/usr/bin/qlmanage")
        process.arguments = ["-p","-o",root.path,file.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
        let deadline = ContinuousClock.now + .seconds(25)
        while process.isRunning {
            if ContinuousClock.now >= deadline { throw URLError(.timedOut) }
            try await Task.sleep(for:.milliseconds(100))
        }
        try Task.checkCancellation()
        let preview = root.appending(path:file.lastPathComponent + ".qlpreview").appending(path:"Preview.html")
        guard process.terminationStatus == 0,
              let size = try? preview.resourceValues(forKeys:[.fileSizeKey]).fileSize,size <= WorkFile.previewLimit,
              let html = try? String(contentsOf:preview,encoding:.utf8),html.contains("class=\"slide\"")
        else { throw CocoaError(.fileReadCorruptFile) }
        let policy = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">"#
        try (policy + html).write(to:preview,atomically:true,encoding:.utf8)
        return preview
    }
}

struct SlideReader:View {
    let url:URL
    @State private var page = 1
    @State private var count = 0
    @State private var zoom = 1.0
    @State private var pageText = ""
    @State private var showText = false

    var body:some View {
        if count < 0 {
            ContentUnavailableView("无法显示幻灯片，请下载原文件",systemImage:"doc.questionmark")
        } else {
            if count > 0 {
                HStack {
                    Menu("第 \(page) / \(count) 页") {
                        Picker("跳转到页",selection:$page) {
                            ForEach(1...count,id:\.self) { Text("第 \($0) 页").tag($0) }
                        }
                        Divider()
                        Button("适配窗口") { zoom = 1 }
                        Button("查看本页文字") { showText = true }.disabled(pageText.isEmpty)
                    }.fixedSize()
                    Button("上一页") { page -= 1 }.disabled(page <= 1)
                    Button("下一页") { page += 1 }.disabled(page >= count)
                    Spacer()
                    Button("缩小") { zoom /= 1.25 }.disabled(zoom <= 0.5)
                    Button("适配") { zoom = 1 }
                    Button("放大") { zoom *= 1.25 }.disabled(zoom >= 4)
                }
            }
            SlidePane(url:url,page:page,zoom:zoom,count:$count,pageText:$pageText)
                .overlay { if count == 0 { ProgressView("正在排版…") } }
                .sheet(isPresented:$showText) {
                    VStack(alignment:.leading,spacing:12) {
                        HStack {
                            Text("第 \(page) 页文字").font(.headline)
                            Spacer()
                            Button("完成") { showText = false }.keyboardShortcut(.defaultAction)
                        }
                        ScrollView { Text(pageText).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                    }.padding(20).frame(minWidth:420,minHeight:260)
                }
        }
    }
}

struct SlidePane:NSViewRepresentable {
    let url:URL
    let page:Int
    let zoom:Double
    @Binding var count:Int
    @Binding var pageText:String

    var review: ((WKWebView) -> Void)?

    final class Delegate:NSObject,WKNavigationDelegate {
        let url:URL
        @Binding var count:Int
        var review: ((WKWebView) -> Void)?
        init(_ url:URL,count:Binding<Int>) {
            self.url = url
            _count = count
        }

        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                     decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
            decisionHandler(action.request.url == url && action.navigationType == .other ? .allow : .cancel)
        }

        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
            webView.evaluateJavaScript("document.querySelectorAll('body > div.slide').length",in:nil,in:.defaultClient) { result in
                if case .success(let value) = result,let pages = value as? Int,pages > 0 { self.count = pages; self.review?(webView) }
                else { self.count = -1 }
            }
        }

        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) { count = -1 }
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) { count = -1 }
        func webViewWebContentProcessDidTerminate(_ webView:WKWebView) { count = -1 }
    }

    func makeCoordinator() -> Delegate { Delegate(url,count:$count) }
    func makeNSView(context:Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame:.zero,configuration:config)
        context.coordinator.review = review
        view.navigationDelegate = context.coordinator
        view.loadFileURL(url,allowingReadAccessTo:url.deletingLastPathComponent())
        return view
    }

    func updateNSView(_ view:WKWebView,context:Context) {
        guard review == nil, count > 0 else { return }
        // Only app code runs in this isolated world. Never evaluate scripts from the document.
        view.callAsyncJavaScript("""
            const slides = document.querySelectorAll('body > div.slide');
            const active = slides[index];
            slides.forEach(s => s.style.display = s === active ? 'block' : 'none');
            Object.assign(document.body.style,{margin:'0',minHeight:'100vh',display:'flex',background:'#eceef1'});
            Object.assign(active.style,{flex:'none',margin:'auto',boxShadow:'none'});
            window.onresize = () => {
                const fit = Math.min(innerWidth / active.offsetWidth, innerHeight / active.offsetHeight);
                active.style.zoom = fit * scale;
            };
            window.onresize();
            window.scrollTo(0,0);
            return active.innerText;
            """,arguments:["index":page-1,"scale":zoom],in:nil,in:.defaultClient) { result in
                switch result {
                case .success(let text):
                    let content = (text as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                    if pageText != content { pageText = content }
                case .failure: context.coordinator.count = -1
                }
            }
    }
}
