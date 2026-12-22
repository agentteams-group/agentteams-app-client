import ATCore
import SwiftUI

extension Workspace {
    func topicParent(_ id:String) -> String? {
        topicDirectories.first { $0.value.contains { $0.roomId == id } }?.key
    }

    func topicScope(_ parent:String) throws -> [String:String] {
        guard canAccessRoom(parent), topicParent(parent) == nil else { throw CancellationError() }
        if let team = teams.first(where:{ $0.text("leaderDMRoomID") == parent }) {
            return ["team":team.text("name")]
        }
        guard let manager = managers.first(where:{ $0.text("roomID") == parent }) else { throw APIError.invalidResponse }
        return ["manager":manager.text("name")]
    }

    func loadTopics(_ parent:String) async throws {
        guard let s = session else { throw CancellationError() }
        let key = UUID()
        topicRevision[parent] = key
        let page = try await api.request(AssistantDirectory.self,server:s.controller,
            path:["api","v1","assistant","conversations"],token:s.accessToken,query:try topicScope(parent))
        guard session?.id == s.id, topicRevision[parent] == key, canAccessRoom(parent),
              parent == page.mainRoomId, page.topics.allSatisfy({$0.roomId != parent}) else { throw CancellationError() }
        let previous = topicDirectories[parent] ?? []
        knownPrivateRooms.formUnion(page.topics.map(\.roomId))
        topicDirectories[parent] = page.topics
        for topic in previous where !page.topics.contains(where:{$0.roomId == topic.roomId && !$0.archived}) {
            if selected == topic.roomId { selected = parent }
            if !page.topics.contains(where:{$0.roomId == topic.roomId}) { clearRoom(topic.roomId) }
        }
    }

    func changeTopic(_ item:AssistantTopic, parent:String, patch:[String:JSONValue]?) async throws {
        struct Receipt: Decodable { let id:String; let deleted:Bool }
        guard let s = session, let entry = topicDirectories[parent]?.first(where:{$0.id == item.id}),
              entry.roomId == item.roomId, entry.archived == item.archived else { throw CancellationError() }
        let endpoint = ["api","v1","assistant","conversations"]
        var scope = try topicScope(parent)
        if var body = patch {
            body["id"] = .string(item.id)
            body["mainRoomId"] = .string(parent)
            let result = try await api.request(AssistantTopic.self,server:s.controller,path:endpoint,
                token:s.accessToken,method:"PATCH",query:scope,body:body)
            guard result.id == item.id, result.roomId == item.roomId else { throw APIError.invalidResponse }
        } else {
            guard entry.archived else { throw CancellationError() }
            scope["id"] = item.id
            scope["mainRoomId"] = parent
            let receipt = try await api.request(Receipt.self,server:s.controller,path:endpoint,
                token:s.accessToken,method:"DELETE",query:scope)
            guard receipt.deleted, receipt.id == item.id else { throw APIError.invalidResponse }
        }
        guard session?.id == s.id else { throw CancellationError() }
        try await loadTopics(parent)
    }

    func openTopic(parent:String, item:AssistantTopic?, draft:String, message:String) async throws {
        guard let s = session else { throw CancellationError() }
        let scope = try topicScope(parent)
        let topic:AssistantTopic
        if let item { topic = item }
        else {
            topic = try await api.request(AssistantTopic.self,server:s.controller,
                path:["api","v1","assistant","conversations"],token:s.accessToken,method:"POST",query:scope,
                body:["id":.string(draft),"mainRoomId":.string(parent),"message":.string(String(message.prefix(300)))])
            guard topic.id == draft, session?.id == s.id else { throw CancellationError() }
            try await loadTopics(parent)
        }
        let id = topic.roomId
        guard id != parent, topicParent(id) == parent, canAccessRoom(id) else { throw CancellationError() }
        if matrix.rooms[id] == nil { try await api.join(s,room:id) }
        let state = try await api.roomState(s,room:id)
        let page = try await api.messages(s,room:id)
        guard session?.id == s.id, canAccessRoom(id), topicParent(id) == parent else { throw CancellationError() }
        var room = matrix.rooms[id] ?? ChatRoom(id:id)
        room.ingestMac(state)
        if room.messages.isEmpty {
            room.ingestMac((page.chunk ?? []).filter { $0.isTimelineEvent })
            room.previousBatch = page.end
        }
        matrix.rooms[id] = room
        rebuild(id)
        if item == nil {
            guard !room.encrypted else { throw APIError.invalidResponse }
            _ = try await api.send(s,room:id,body:message,transactionID:draft,mention:assistantPeer(in:room))
        }
        guard session?.id == s.id, canAccessRoom(id) else { throw CancellationError() }
        openRoom(id)
    }
}

struct TopicBrowserButton: View {
    let store:Workspace
    let parent:Conversation?
    @State private var open = false
    var body:some View {
        Button { open = true } label: {
            Image(systemName:parent == nil ? "archivebox" : "bubble.left.and.bubble.right").frame(width:24,height:28)
        }.buttonStyle(.plain).help(parent == nil ? "所有助手的已归档会话" : "切换或新建会话")
            .sheet(isPresented:$open) { TopicBrowser(store:store,parent:parent) }
    }
}

private struct TopicBrowser:View {
    let store:Workspace
    let parent:Conversation?
    @Environment(\.dismiss) var dismiss
    @State private var archive = false
    @State private var filter = ""
    @State private var draft = UUID().uuidString
    @State private var text = ""
    @State private var editing:AssistantTopic?
    @State private var deleting:AssistantTopic?
    @State private var title = ""
    @State private var error = ""
    @State private var busy = false
    var archived:Bool { parent == nil || archive }
    var parents:[Conversation] { parent.map { [$0] } ?? store.listedRooms(store.conversations).filter(\.assistant) }

    func run(_ action:@escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do { try await action() } catch { self.error = "操作失败，请刷新后重试。" }
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(parent?.title ?? "已归档会话").font(.headline)
                Spacer()
                if parent != nil { Button(archive ? "最近会话" : "已归档") { archive.toggle(); filter = "" } }
                Button("关闭") { dismiss() }
            }
            TextField("搜索会话",text:$filter)
            List {
                ForEach(parents) { main in
                    Section(main.title) {
                        if !archived { Button("返回主会话") { store.openRoom(main.id); dismiss() } }
                        let rows = (store.topicDirectories[main.id] ?? []).filter {
                            $0.archived == archived && (filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter))
                        }
                        if rows.isEmpty { Text("暂无匹配会话").foregroundStyle(.secondary) }
                        ForEach(rows) { item in
                            HStack {
                                Button(item.title) { run {
                                    try await store.openTopic(parent:main.id,item:item,draft:draft,message:"")
                                    dismiss()
                                }}.disabled(archived).lineLimit(1)
                                Spacer()
                                Menu {
                                    if !archived { Button("重命名") { title = item.title; editing = item } }
                                    if item.deleting != true {
                                        Button(archived ? "恢复" : "归档") { run {
                                            try await store.changeTopic(item,parent:main.id,patch:["archived":.bool(!item.archived)])
                                        }}
                                    }
                                    if archived { Button(item.deleting == true ? "重试删除" : "永久删除",role:.destructive) { deleting = item } }
                                } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                            }
                        }
                    }
                }
            }
            if let parent, !archived {
                HStack {
                    TextField("输入第一条消息",text:$text)
                    Button("新建并发送") { run {
                        try await store.openTopic(parent:parent.id,item:nil,draft:draft,message:text)
                        dismiss()
                    }}.disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }.padding(20).frame(width:460,height:480).disabled(busy).interactiveDismissDisabled(busy)
        .task { for main in parents { do { try await store.loadTopics(main.id) } catch { self.error = "部分会话加载失败" } } }
        .alert("重命名会话",isPresented:Binding(get:{ editing != nil },set:{ if !$0 { editing = nil } }),presenting:editing) { item in
            TextField("名称",text:$title)
            Button("取消",role:.cancel) {}
            Button("保存") { if let parent { run { try await store.changeTopic(item,parent:parent.id,patch:["title":.string(title)]) } } }
                .disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || title.count > 64)
        }
        .alert("永久删除会话？",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { item in
            Button("取消",role:.cancel) {}
            Button("永久删除",role:.destructive) {
                if let id = store.topicParent(item.roomId) { run { try await store.changeTopic(item,parent:id,patch:nil) } }
            }
        } message: { item in Text("将删除「"+item.title+"」的 Matrix 房间、聊天记录和助手会话数据，无法恢复。") }
    }
}
