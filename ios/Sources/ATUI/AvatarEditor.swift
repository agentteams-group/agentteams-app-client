import SwiftUI
import ATCore
import ImageIO
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

private struct PresetTile: View {
    let library: AvatarLibrary
    let item: AvatarCatalog.Preset
    let selected: Bool
    @State private var image: CGImage?

    var body: some View {
        Color.secondary.opacity(0.1).aspectRatio(1,contentMode:.fit)
            .overlay {
                if let image { Image(decorative:image,scale:1).resizable().scaledToFill() }
                else { Image(systemName:"person.crop.square") }
            }.clipShape(RoundedRectangle(cornerRadius:13))
            .overlay {
                if selected { RoundedRectangle(cornerRadius:13).stroke(Color.actionPrimary,lineWidth:2) }
            }.overlay(alignment:.bottomTrailing) {
                if selected { Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette)
                    .foregroundStyle(.white,Color.actionPrimary).offset(x:3,y:3) }
            }
            .accessibilityLabel(item.label)
            .task(id:item.id) {
                image = nil
                guard let bytes = try? await library.image(item.id), !Task.isCancelled else { return }
                image = thumbnail(bytes)
            }
    }
}

private func thumbnail(_ data: Data, size: Int = 256) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source,0,[
        kCGImageSourceCreateThumbnailFromImageAlways:true,
        kCGImageSourceCreateThumbnailWithTransform:true,
        kCGImageSourceThumbnailMaxPixelSize:size
    ] as CFDictionary)
}

struct AvatarEditor<Current:View,Connection:View>: View {
    let library: AvatarLibrary
    let name: String
    @ViewBuilder let current: () -> Current
    @ViewBuilder let connection: () -> Connection
    let updated: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var catalog: AvatarCatalog?
    @State private var series = "open-peeps"
    @State private var choice: AvatarSelection?
    @State private var crop: CGImage?
    @State private var busy = false
    @State private var expired = false
    @State private var error = ""
    @State private var stale = false
    #if os(iOS)
    @State private var picker: PhotosPickerItem?
    #else
    @State private var importing = false
    #endif

    private var selected: String? {
        if case .preset(let id) = choice { return id }
        return nil
    }
    private var items: [AvatarCatalog.Preset] { catalog?.presets.filter { $0.series == series } ?? [] }

    var body: some View {
        VStack(spacing:14) {
            HStack {
                Button(crop == nil ? "取消" : "返回") {
                    if crop != nil { crop = nil } else { dismiss() }
                }.frame(minHeight:36)
                Spacer()
            }.overlay { Text(crop == nil ? "更换头像" : "调整照片").font(.headline) }
            if let crop {
                AvatarCrop(image:crop) { data in
                    if let data { choice = .image(data,"image/png"); error = "" }
                    else { error = "无法裁剪照片，请重新选择" }
                    self.crop = nil
                }
            } else if expired {
                Button("重试") { Task { await load() } }
                connection()
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing:14) {
                        preview.frame(width:78,height:78).clipShape(RoundedRectangle(cornerRadius:21))
                        Text(name).font(.headline)
                        controls
                        if let catalog {
                            ScrollViewReader { proxy in
                                ScrollView(.horizontal,showsIndicators:false) {
                                    HStack(spacing:6) {
                                        ForEach(catalog.series) { tab in
                                            Button(tab.label) { series = tab.id }
                                                .padding(.horizontal,10).frame(minHeight:40)
                                                .background(series == tab.id ? Color.actionPrimary.opacity(0.2) : .clear,
                                                            in:RoundedRectangle(cornerRadius:10))
                                                .accessibilityAddTraits(series == tab.id ? .isSelected : [])
                                                .id(tab.id)
                                        }
                                    }
                                }.onAppear { proxy.scrollTo(series,anchor:.center) }
                            }
                            if series == "open-peeps" {
                                HStack(alignment:.top,spacing:14) {
                                    grid("男生",items.filter(\.male),3)
                                    grid("女生",items.filter { !$0.male },3)
                                }
                            } else { grid("",items,5) }
                        } else if !stale { ProgressView() }
                        if stale {
                            Button(catalog == nil ? "头像库加载失败，点击重试" : "正在显示缓存，点击重试") {
                                Task { await load() }
                            }
                        }
                    }.padding(4)
                }
                if !error.isEmpty { Text(error).font(.caption).foregroundStyle(Color.danger) }
                Button { Task { await save() } } label: {
                    Text(busy ? "保存中…" : "保存头像").font(.headline)
                        .frame(maxWidth:.infinity,minHeight:46)
                        .foregroundStyle(Color.actionPrimaryInk)
                        .background(Color.actionPrimary,in:RoundedRectangle(cornerRadius:13))
                }.disabled(choice == nil).opacity(choice == nil ? 0.4 : 1)
            }
        }.padding(18).buttonStyle(.plain).disabled(busy).interactiveDismissDisabled(busy)
            .task(id:ObjectIdentifier(library)) { await load() }
    }

    @ViewBuilder private var preview: some View {
        if let selected,let item = catalog?.presets.first(where:{ $0.id == selected }) {
            PresetTile(library:library,item:item,selected:false)
        } else if case .image(let data,_) = choice,let image = thumbnail(data) {
            Image(decorative:image,scale:1).resizable().scaledToFill()
        } else { current() }
    }

    private var controls: some View {
        HStack(spacing:10) {
            #if os(iOS)
            PhotosPicker(selection:$picker,matching:.images,preferredItemEncoding:.current) {
                Label("从相册选择",systemImage:"photo").fixedSize()
            }.task(id:picker) {
                guard let picker else { return }
                let data = try? await picker.loadTransferable(type:Data.self)
                guard !Task.isCancelled else { return }
                accept(data)
                self.picker = nil
            }
            #else
            Button("上传图片",systemImage:"photo") { importing = true }
                .fileImporter(isPresented:$importing,allowedContentTypes:[.png,.jpeg,.webP,.gif]) { result in
                    guard let url = try? result.get() else { return }
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let file = try? FileHandle(forReadingFrom:url)
                    defer { try? file?.close() }
                    accept(try? file?.read(upToCount:2_097_153))
                }
            #endif
            Button("随机换一个",systemImage:"shuffle") {
                if let next = items.filter({ $0.id != selected }).randomElement() {
                    choice = .preset(next.id)
                    error = ""
                }
            }.disabled(items.isEmpty).fixedSize()
        }.font(.subheadline).frame(minHeight:44).padding(.horizontal,12)
            .background(Color.secondary.opacity(0.09),in:RoundedRectangle(cornerRadius:12))
    }

    private func grid(_ title:String,_ options:[AvatarCatalog.Preset],_ columns:Int) -> some View {
        VStack(alignment:.leading) {
            if !title.isEmpty { Text(title).font(.caption).foregroundStyle(.secondary) }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:9),count:columns),spacing:10) {
                ForEach(options) { item in
                    Button { choice = .preset(item.id); error = "" } label: {
                        PresetTile(library:library,item:item,selected:item.id == selected)
                    }.accessibilityLabel(item.label).accessibilityIdentifier("avatar.preset." + item.id)
                        .accessibilityAddTraits(selected == item.id ? .isSelected : [])
                }
            }
        }
    }

    private func accept(_ data:Data?) {
        guard let data,data.count <= 2 << 20,let source = CGImageSourceCreateWithData(data as CFData,nil),
              let type = CGImageSourceGetType(source) as String?,
              let mime = UTType(type)?.preferredMIMEType, ["image/png","image/jpeg","image/gif","image/webp"].contains(mime),
              let image = thumbnail(data,size:1536) else {
            error = "请选择 2 MB 以内的 PNG、JPEG、WebP 或 GIF 图片"
            return
        }
        error = ""
        if CGImageSourceGetCount(source) > 1 { choice = .image(data,mime) }
        else { crop = image }
    }

    private func load() async {
        expired = false
        stale = false
        catalog = await library.cached
        do {
            let fresh = try await library.refresh()
            guard !Task.isCancelled else { return }
            catalog = fresh
            if !fresh.series.contains(where:{ $0.id == series }) { series = fresh.series[0].id }
            if let selected,!fresh.presets.contains(where:{ $0.id == selected }) { choice = nil }
        } catch APIError.http(401,_) { expired = true }
        catch { stale = true }
    }

    private func save() async {
        guard let choice,!busy else { return }
        busy = true
        defer { busy = false }
        do {
            let synced = try await library.save(choice,name:name)
            updated(synced)
            if synced { dismiss() }
            else { error = "网页头像已保存，聊天头像同步失败，请重新保存。" }
        } catch APIError.http(401,_) { expired = true }
        catch { self.error = "头像保存失败，请重试。" }
    }
}

private struct AvatarCrop: View {
    let image: CGImage
    let finish: (Data?) -> Void
    @State private var zoom: CGFloat = 1
    @State private var origin = CGSize.zero
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { area in
            let side = min(area.size.width,area.size.height)
            let scale = side * zoom / CGFloat(min(image.width,image.height))
            let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
            let dx = (w-side)/2, dy = (h-side)/2
            let x = min(dx,max(-dx,origin.width+drag.width))
            let y = min(dy,max(-dy,origin.height+drag.height))
            Image(decorative:image,scale:1).resizable().frame(width:w,height:h)
                .offset(x:x,y:y).frame(width:side,height:side)
                .clipShape(RoundedRectangle(cornerRadius:side*0.28))
                .contentShape(Rectangle())
                .gesture(DragGesture().updating($drag) { v,d,_ in d = v.translation }
                    .onEnded { v in
                        origin = CGSize(width:min(dx,max(-dx,origin.width+v.translation.width)),
                                        height:min(dy,max(-dy,origin.height+v.translation.height)))
                    })
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .overlay(alignment:.bottom) {
                    Button("使用照片") {
                        let buffer = NSMutableData()
                        let rect = CGRect(x:(dx-x)/scale,y:(dy-y)/scale,width:side/scale,height:side/scale)
                        guard let cut = image.cropping(to:rect),
                              let ctx = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
                              let out = CGImageDestinationCreateWithData(buffer,UTType.png.identifier as CFString,1,nil)
                        else { finish(nil); return }
                        ctx.interpolationQuality = .high
                        ctx.draw(cut,in:CGRect(x:0,y:0,width:512,height:512))
                        guard let result = ctx.makeImage() else { finish(nil); return }
                        CGImageDestinationAddImage(out,result,nil)
                        finish(CGImageDestinationFinalize(out) ? buffer as Data : nil)
                    }.padding(12).background(.regularMaterial,in:Capsule())
                }
        }
        Text("拖动照片调整位置").font(.caption)
        Slider(value:$zoom,in:1...4)
        Button("重置") { zoom = 1; origin = .zero }
    }
}
