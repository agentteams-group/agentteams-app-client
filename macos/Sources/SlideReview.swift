import SwiftUI
import WebKit
import ATCore

struct SlideReview: View {
    let store: Workspace
    let room: String
    let files: [WorkFile]
    let preferred: WorkFile?
    let locators: [WorkFile]
    let focus: Bool
    let jump: SlideJump?
    let loading, failed: Bool
    let refresh: () -> Void
    @State private var pinned: WorkFile?
    @State private var editing: (id:String,page:Int,region:SlideEdit,owner:String)?
    @State private var following = true
    @State private var page = 1
    @State private var count = 0
    @State private var preview: OfficePreview?
    @State private var displayed: WorkFile?
    @State private var failure: String?
    @State private var sheet: WorkFile?
    @State private var handled: UUID?
    @State private var retry = 0

    private var draft: WorkFile? { WorkFile.liveDeck(files,matching:pinned ?? preferred) }
    private var active: WorkFile? { following ? draft ?? preferred : pinned ?? preferred }
    private var choices: [WorkFile] {
        var available = files
        for file in [pinned,displayed].compactMap({ $0 }) where !available.contains(where:{ $0.id == file.id }) {
            available.append(file)
        }
        return available
    }
    private var locator: WorkFile? {
        guard following,let draft,case .task(let task,_) = draft.source else { return nil }
        return locators.first {
            guard case .task(let node,let entry) = $0.source else { return false }
            return node.id == task.id && node.team == task.team && entry.text("kind") == "intermediate" && !$0.sensitive
        }
    }

    var body: some View {
        Group {
            if let preview,let displayed,count >= 0 {
                SlidePages(url:preview.url,focus:focus,
                           edit:editing.flatMap { $0.id == locator?.id && displayed.id == draft?.id && $0.page == page ? ($0.region,$0.owner) : nil },
                           page:$page,count:$count,turn:turn) {
                    toolbar(displayed)
                } controls: {
                    controls(displayed)
                }.id(preview.url)
                    .disabled(displayed.id != active?.id)
                    .overlay(alignment:.top) {
                        if displayed.id != active?.id { ProgressView("正在更新…").controlSize(.small).padding(8) }
                    }
            } else {
                HStack(spacing:0) {
                    if !focus {
                        VStack(alignment:.leading) {
                            Text("页面列表").bold()
                            Text("暂无页面").foregroundStyle(Color.muted).padding(.top)
                            Spacer()
                        }.padding().frame(width:220,alignment:.leading)
                        Divider()
                    }
                    VStack {
                        if let active { toolbar(active) }
                        if failure != nil || count < 0 {
                            ContentUnavailableView(failure ?? "无法显示幻灯片",systemImage:"doc.questionmark",
                                description:Text("请重试或通过文件操作下载原稿。"))
                        } else if loading || active != nil {
                            ProgressView("正在读取演示稿…").frame(maxWidth:.infinity,maxHeight:.infinity)
                        } else {
                            ContentUnavailableView("等待演示稿",systemImage:"rectangle.on.rectangle",
                                description:Text("可先在任务群聊中查看制作进度。"))
                            Button("刷新任务文件",action:refresh)
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }
        }
        .overlay(alignment:.top) { if failed { Text("部分文件读取失败，请刷新重试。").foregroundStyle(Color.danger) } }
        .sheet(item:$sheet) { FilePreview(store:store,file:$0) }
        .task(id:[active?.id,String(retry)]) { await load() }
        .task(id:[active?.id,locator?.id,count > 0 && displayed?.id == active?.id ? "ready" : nil]) { await followPage() }
        .onChange(of:jump?.id,initial:true) { handleJump() }
        .onChange(of:count > 0 ? page : 0,initial:true) {
            store.speechFocus = (room, count > 0 ? "PPT 第\(page)页" : "PPT")
        }
        .onDisappear { if store.speechFocus?.room == room { store.speechFocus = nil } }
        .onChange(of:loading) { handleJump() }
    }

    private func toolbar(_ file:WorkFile) -> some View {
        HStack {
            Text(count > 0 ? "第 \(page) 页 / \(count)" : "演示稿").bold().monospacedDigit()
            Spacer()
            if draft != nil {
                Button(following ? "跟随更新中" : "跟随最新稿") {
                    pinned = file
                    following.toggle()
                }.buttonStyle(.link)
            }
            Picker("演示稿及版本",selection:Binding(get:{ file.id },set:{ id in
                if let target = choices.first(where:{ $0.id == id }) { select(target,at:1) }
            })) {
                ForEach(choices) { Text($0.reviewLabel).tag($0.id) }
            }.labelsHidden().frame(maxWidth:380).help(file.reviewLabel)
            Button { sheet = file } label: { Image(systemName:"ellipsis.circle") }.help("文件操作")
            Button {
                if failure != nil || count < 0 { retry += 1 }
                refresh()
            } label: { Image(systemName:"arrow.clockwise") }.disabled(loading).help("刷新任务文件")
        }.buttonStyle(.plain).padding(.horizontal,16).frame(height:56)
    }

    private func controls(_ file:WorkFile) -> some View {
        HStack {
            Button("上一页") { turn(page-1) }.disabled(page <= 1)
            Spacer()
            Button("下一页") { turn(page+1) }.disabled(page >= count)
            Spacer()
            Button("＋ 批注本页") { annotate(file) }.foregroundStyle(Color.tabIndicator)
                .disabled(!canAnnotate)
        }.buttonStyle(.plain).frame(height:54).padding(.horizontal,18)
    }

    private var canAnnotate: Bool {
        let draft = store.drafts[room]
        return count > 0 && page <= count && page <= 9999 && store.selected == room && store.canPost(room)
            && draft?.edit == nil && draft?.attempt == nil && !store.sending.contains(room)
    }
    private func annotate(_ file:WorkFile) {
        guard canAnnotate else { return }
        turn(page)
        var draft = store.drafts[room] ?? Draft()
        let request = SlideJump(page:page,reference:file.reviewReference).request
        guard !draft.text.contains(request) else { return }
        draft.text += (draft.text.isEmpty ? "" : "\n") + request
        draft.transaction = UUID().uuidString
        store.drafts[room] = draft
    }
    private func handleJump() {
        guard !loading,let jump,jump.id != handled,let file = jump.resolve(choices) else { return }
        handled = jump.id
        select(file,at:jump.page)
    }
    private func turn(_ number:Int) {
        if let active { select(active,at:number) }
    }
    private func select(_ file:WorkFile,at number:Int) {
        page = count > 0 && active?.id == file.id ? min(number,count) : number
        pinned = file
        following = false
    }
    private func followPage() async {
        editing = nil
        guard count > 0,displayed?.id == active?.id,let locator,let active,let login = store.signed,
              let data = try? await locator.read(login,limit:4096),!Task.isCancelled,
              let next = active.reviewPosition(data),next.page <= count else { return }
        page = next.page
        guard let region = next.edit,case .task(let node,_) = active.source else { return }
        let name = String(node.owner.split(separator:":").first ?? "").trimmingCharacters(in:CharacterSet(charactersIn:"@"))
        editing = (locator.id,page,region,name.isEmpty ? "Agent" : name)
        try? await Task.sleep(for:.seconds(max(0,region.expires - Date().timeIntervalSince1970)))
        if !Task.isCancelled { editing = nil }
    }
    private func clearPreview() {
        preview = nil
        displayed = nil
        count = 0
    }
    private func load() async {
        failure = nil
        guard let active,let login = store.signed else { clearPreview(); return }
        guard !active.tooLargeToPreview else { clearPreview(); failure = "演示稿超过 32 MB 预览上限"; return }
        do {
            let bytes = try await active.read(login,limit:WorkFile.previewLimit)
            try Task.checkCancellation()
            let office = try await OfficePreview(bytes,type:active.type,name:active.displayName)
            try Task.checkCancellation()
            guard store.session?.id == login.account.id else { return }
            count = 0
            displayed = active
            preview = office
        } catch {
            if !Task.isCancelled { clearPreview(); failure = "无法读取演示稿" }
        }
    }
}

// The full page and visible thumbnails share a single local, script-disabled Quick Look document.
private struct SlidePages<Header:View,Controls:View>: View {
    let url: URL
    let focus: Bool
    let edit: (SlideEdit,String)?
    @Binding var page: Int
    @Binding var count: Int
    let turn: (Int) -> Void
    @ViewBuilder let header: () -> Header
    @ViewBuilder let controls: () -> Controls
    @State private var web: WKWebView?
    @State private var visible = Set<Int>()
    @State private var thumbs = [Int:NSImage]()
    @State private var rendered: Int?
    @State private var image: NSImage?
    @State private var pageText = ""

    var body: some View {
        HStack(spacing:0) {
            if !focus {
                VStack(spacing:0) {
                    HStack {
                        Text("页面").bold()
                        Spacer()
                        Text("\(page) / \(max(0,count))").monospacedDigit().foregroundStyle(Color.muted)
                        Button { turn(page-1) } label: { Image(systemName:"chevron.up") }.disabled(page <= 1).help("上一页")
                        Button { turn(page+1) } label: { Image(systemName:"chevron.down") }.disabled(page >= count).help("下一页")
                    }.buttonStyle(.plain).padding(.horizontal,16).frame(height:56)
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing:4) {
                                ForEach(1..<(max(0,count)+1),id:\.self) { index in
                                    thumbnail(index).id(index)
                                        .onAppear { visible.insert(index) }
                                        .onDisappear { visible.remove(index) }
                                }
                            }.padding(.horizontal,10)
                        }.onChange(of:page,initial:true) { proxy.scrollTo(page) }
                         .onChange(of:count) { proxy.scrollTo(page) }
                    }
                }.frame(width:226)
                Divider()
            }
            VStack(spacing:0) {
                header()
                ZStack {
                    SlidePane(url:url,page:1,zoom:1,count:$count,pageText:.constant("")) { view in
                        page = min(page,max(count,1))
                        web = view
                    }.allowsHitTesting(false).accessibilityHidden(true)
                    Color(nsColor:.windowBackgroundColor)
                    if let image,rendered == page {
                        Image(nsImage:image).resizable().scaledToFit()
                            .overlay { if let edit { SlideEditOverlay(region:edit.0,owner:edit.1) } }
                            .padding(14).accessibilityLabel(pageText)
                    } else { ProgressView("正在排版…") }
                }.padding(.horizontal,14)
                controls()
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .task(id:[web == nil ? 0 : page] + visible.sorted()) { await render() }
    }

    private func thumbnail(_ index:Int) -> some View {
        Button { turn(index) } label: {
            HStack(spacing:6) {
                Text("\(index)").font(.caption).monospacedDigit().frame(width:22)
                ZStack {
                    Color.canvas
                    if let value = thumbs[index] { Image(nsImage:value).resizable().scaledToFit() }
                }.aspectRatio(16/9,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:5))
                 .overlay(RoundedRectangle(cornerRadius:5).stroke(page == index ? Color.tabIndicator : Color.secondary.opacity(0.15),lineWidth:1.5))
            }.padding(7).background(page == index ? Color.tabIndicator.opacity(0.1) : Color.clear,in:RoundedRectangle(cornerRadius:10))
        }.buttonStyle(.plain).accessibilityLabel("第 \(index) 页")
    }

    @MainActor private func render() async {
        guard let web,count > 0 else { return }
        if thumbs.count > 24 { thumbs = thumbs.filter { visible.contains($0.key) } }
        let current = page
        let pending = visible.sorted().filter { $0 != current && thumbs[$0] == nil }
        for index in [current] + pending {
            if Task.isCancelled { return }
            if current == index && rendered == current && thumbs[current] != nil { continue }
            do {
                let script = """
                    const slides = document.querySelectorAll('body > div.slide');
                    const active = slides[index];
                    slides.forEach(s => s.style.display = s === active ? 'block' : 'none');
                    Object.assign(document.body.style,{margin:'0',overflow:'hidden',background:'white'});
                    Object.assign(active.style,{margin:'0',boxShadow:'none',zoom:'1'});
                    const fit = Math.min(innerWidth / active.offsetWidth, innerHeight / active.offsetHeight);
                    active.style.zoom = fit;
                    window.scrollTo(0,0);
                    const r = active.getBoundingClientRect();
                    return [r.x,r.y,r.width,r.height,active.innerText];
                    """
                let result: Any? = try await withCheckedThrowingContinuation { continuation in
                    web.callAsyncJavaScript(script,arguments:["index":index-1],in:nil,in:.defaultClient) {
                        continuation.resume(with:$0)
                    }
                }
                try Task.checkCancellation()
                guard let info = result as? [Any],info.count == 5,
                      let x = info[0] as? Double,let y = info[1] as? Double,
                      let w = info[2] as? Double,let h = info[3] as? Double,w > 0,h > 0 else { throw APIError.invalidResponse }
                let config = WKSnapshotConfiguration()
                config.rect = CGRect(x:x,y:y,width:w,height:h)
                config.snapshotWidth = NSNumber(value:min(1,w/h) * (index == current ? 1100 : 185))
                let picture = try await web.takeSnapshot(configuration:config)
                try Task.checkCancellation()
                if index == current {
                    pageText = info[4] as? String ?? ""
                    image = picture
                    rendered = index
                }
                thumbs[index] = index == current ? picture.thumbnailForReview() : picture
            } catch {
                if !Task.isCancelled && index == current { count = -1 }
                return
            }
        }
    }
}

private extension NSImage {
    func thumbnailForReview() -> NSImage {
        let scale = 185 / max(1,size.width,size.height)
        let thumbnail = NSImage(size:CGSize(width:size.width*scale,height:size.height*scale))
        thumbnail.lockFocus()
        draw(in:CGRect(origin:.zero,size:thumbnail.size))
        thumbnail.unlockFocus()
        return thumbnail
    }
}

private struct SlideEditOverlay: View {
    let region: SlideEdit
    let owner: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let color = Color(red:0,green:0.48,blue:0.4)
            let right = w * (region.x + region.width) + 7
            let beside = region.y <= 0.12 && right + 180 <= w
            let labelY = h * region.y >= 26 ? h * region.y - 26 : h * (region.y + region.height) + 4
            RoundedRectangle(cornerRadius:5)
                .fill(color.opacity(pulse ? 0.09 : 0))
                .overlay(RoundedRectangle(cornerRadius:5).stroke(color,lineWidth:2))
                .shadow(color:color.opacity(0.4),radius:pulse ? 6 : 1)
                .frame(width:w * region.width,height:h * region.height)
                .offset(x:w * region.x,y:h * region.y)
            Label(owner + " 正在编辑",systemImage:"pencil")
                .font(.caption.bold()).foregroundStyle(.white).lineLimit(1)
                .padding(.horizontal,7).frame(height:22).background(color,in:RoundedRectangle(cornerRadius:5))
                .frame(width:min(180,w),alignment:.leading)
                .offset(x:beside ? right : max(0,min(w - 180,w * region.x)),
                        y:beside ? h * region.y : max(0,min(h - 22,labelY)))
        }
        .allowsHitTesting(false)
        .onAppear {
            if !reduceMotion { withAnimation(.easeInOut(duration:1.4).repeatForever()) { pulse = true } }
        }
    }
}
