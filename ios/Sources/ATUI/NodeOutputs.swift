import SwiftUI
import ATCore

struct NodeOutputSource: Identifiable, Hashable, Sendable {
    let id, title, status: String

    static func plan(task: BoardTask, nodes: [TaskNode]) -> [Self] {
        var sources = nodes.map { Self(id:$0.taskId,title:$0.title ?? $0.id,status:$0.status ?? "") }
        if !sources.contains(where:{ $0.id == task.taskID }) {
            sources.insert(Self(id:task.taskID,title:"当前任务",status:task.status),at:0)
        }
        return sources
    }
}

struct NodeOutputCatalog {
    typealias Output = Result<[WorkspaceFile],Error>
    var results: [NodeOutputSource:Output] = [:]

    func pending(_ sources: [NodeOutputSource], scope: String?) -> [NodeOutputSource] {
        sources.filter { source in
            if let scope, scope != source.id { return false }
            if case .success = results[source] { return false }
            return true
        }
    }

    static func load(_ sources: [NodeOutputSource], api: APIClient, session: AccountSession,
                     task: BoardTask) async -> [NodeOutputSource:Output] {
        await withTaskGroup(of:(NodeOutputSource,Output).self) { group in
            var pending = sources.makeIterator()
            var loaded = [NodeOutputSource:Output]()
            func enqueue() {
                guard !Task.isCancelled, let source = pending.next() else { return }
                group.addTask {
                    do {
                        let files = try await api.nodeOutputs(session,task:task,id:source.id,pending:source.status == "pending")
                        return (source,.success(files))
                    } catch { return (source,.failure(error)) }
                }
            }
            for _ in 0..<4 { enqueue() }
            for await (source,result) in group {
                loaded[source] = result
                enqueue()
            }
            return loaded
        }
    }
}

struct NodeOutputs: View {
    let store: AppStore
    let task: BoardTask
    let nodes: [TaskNode]
    @Binding var scope: String?
    @Binding var catalog: NodeOutputCatalog
    @Environment(\.dynamicTypeSize) private var size
    @State private var retry = 0
    @State private var loading = true

    private struct Request: Equatable {
        let sources: [NodeOutputSource]
        let retry: Int
    }

    var body: some View {
        let sources = NodeOutputSource.plan(task:task,nodes:nodes)
        let visible = sources.filter { scope == nil || scope == $0.id }
        let count = visible.reduce(0) { total, source in
            guard case .success(let files) = catalog.results[source] else { return total }
            return total + files.count
        }
        let incomplete = !catalog.pending(visible,scope:nil).isEmpty
        let controls = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) : AnyLayout(HStackLayout())
        VStack(alignment:.leading,spacing:0) {
            controls {
                Menu {
                    Button("全部节点") { scope = nil }
                    ForEach(sources) { source in
                        Button { scope = source.id } label: {
                            Text(source.title)
                            Text(source.id)
                        }.accessibilityIdentifier("node.source.\(source.id)")
                    }
                } label: {
                    HStack(spacing:4) {
                        Image(systemName:"square.stack.3d.up")
                        Text(scope == nil ? "全部节点" : visible.first?.title ?? "节点已变更")
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Image(systemName:"chevron.down")
                    }.frame(minHeight:44)
                }.accessibilityIdentifier("node.scope")
                if !size.isAccessibilitySize { Spacer(minLength:4) }
                HStack(spacing:8) {
                    if loading { ProgressView().controlSize(.small).accessibilityLabel("正在读取产物") }
                    else { Text("\(count) 个文件").font(.meta).foregroundStyle(Color.muted) }
                    if scope != nil {
                        Button("查看全部") { scope = nil }.buttonStyle(ActionStyle(primary:false))
                    }
                }.fixedSize(horizontal:true,vertical:false)
            }.padding(.horizontal,14)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:8) {
                    if visible.isEmpty { Text("原执行节点已不在当前计划中。").foregroundStyle(Color.muted) }
                    else if !loading && count == 0 && !incomplete {
                        Text("暂无节点产物").foregroundStyle(Color.muted)
                    }
                    ForEach(visible) { source in
                        switch catalog.results[source] {
                        case .success(let files):
                            if !files.isEmpty && scope == nil {
                                Text(source.title).font(.bar).padding(.top,4).accessibilityAddTraits(.isHeader)
                            }
                            ForEach(files) { file in
                                FileRow(store:store,file:file,origin:source.id == task.taskID ? nil : source.title,showOrigin:false)
                            }
                        case .failure(let error):
                            ErrorBanner(text:source.title + " · " + connectionMessage(error))
                        case nil: EmptyView()
                        }
                    }
                    if !loading && incomplete {
                        Button("重试未加载节点") { retry += 1 }.buttonStyle(ActionStyle(primary:false))
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
            }.id(scope)
        }.task(id:Request(sources:visible,retry:retry)) {
            guard let session = store.session else { return }
            let needed = catalog.pending(sources,scope:scope)
            loading = !needed.isEmpty
            let results = await NodeOutputCatalog.load(needed,api:store.api,session:session,task:task)
            guard !Task.isCancelled, session.id == store.session?.id else { return }
            catalog.results.merge(results) { _,new in new }
            loading = false
        }
    }
}
