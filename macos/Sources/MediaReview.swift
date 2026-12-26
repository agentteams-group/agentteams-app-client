import SwiftUI
import ATCore

struct MediaReview: View {
    let store: Workspace
    let context: TaskWorkspaceContext
    let children: [WorkItemRecord]
    @State private var catalogs: [String:[WorkFile]] = [:]
    @State private var loaded: [String:String] = [:]
    @State private var pinned: String?
    @State private var refresh = 0
    @State private var loading = false
    @State private var failed = false

    private var tasks: [WorkItemRecord] {
        let current = store.records.first { $0.id == context.item.id } ?? context.item
        return [current] + children.filter { !$0.workflowNode && !$0.key.isEmpty && $0.id != current.id }
    }
    private var files: [WorkFile] {
        var versions = Set<[String]>()
        return tasks.flatMap { catalogs[$0.id] ?? [] }.filter { file in
            guard case .task(_,let entry) = file.source else { return false }
            let version = entry.text("version")
            return versions.insert([file.path, version.isEmpty ? file.id : version]).inserted
        }
    }

    var body: some View {
        let choices = files
        let selected = choices.first { $0.id == pinned } ?? preferred(choices)
        VStack(spacing:0) {
            HStack {
                if let selected {
                    Picker("版本",selection:Binding(get:{ selected.id },set:{ pinned = $0 })) {
                        ForEach(choices) { file in
                            Text(label(file)).tag(file.id)
                        }
                    }.lineLimit(1)
                } else {
                    Text(context.kind == .ppt ? "演示文稿" : "视频").bold()
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button { refresh += 1 } label: { Image(systemName:"arrow.clockwise") }
                    .disabled(loading).help("刷新任务文件").accessibilityLabel("刷新任务文件")
            }.padding(12)
            Divider()
            if failed { Text("部分任务文件读取失败，请刷新重试。").foregroundStyle(Color.danger).padding(8) }
            if loading && pinned == nil && !context.detail.rows("artifacts").isEmpty {
                ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if let selected {
                FilePreview(embedded:true,store:store,file:selected).id(selected.id)
            } else {
                ContentUnavailableView(loading ? "读取任务文件中" : "等待可预览的文件",systemImage:context.kind.symbol,
                    description:Text("可先查看任务进度，在群聊中与成员沟通。"))
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
        .task(id:[String(refresh)] + tasks.map { $0.id + "/" + $0.status }) {
            guard let session = store.session else { return }
            loading = true
            failed = false
            defer { if !Task.isCancelled { loading = false } }
            for task in tasks {
                let key = "\(refresh)/\(task.status)"
                if loaded[task.id] == key { continue }
                if task.id == context.item.id && refresh == 0 && task.status == context.item.status && !context.files.isEmpty {
                    catalogs[task.id] = context.files
                } else {
                    do {
                        let list = try await store.api.outputs(session,task:task)
                        guard !Task.isCancelled, store.session?.id == session.id else { return }
                        catalogs[task.id] = list.filter(context.kind.accepts)
                    } catch {
                        if Task.isCancelled { return }
                        failed = true
                        continue
                    }
                }
                loaded[task.id] = key
            }
        }
    }

    private func preferred(_ files: [WorkFile]) -> WorkFile? {
        for final in context.detail.rows("artifacts") where !final.text("version").isEmpty {
            if let match = files.first(where:{ file in
                guard case .task(_,let entry) = file.source else { return false }
                return file.path == final.text("name") && entry.text("version") == final.text("version")
            }) { return match }
        }
        return files.first
    }

    private func label(_ file: WorkFile) -> String {
        guard case .task(_,let entry) = file.source else { return file.name }
        let draft = entry.text("kind") == "intermediate" ? "草稿 · " : ""
        let version = entry.text("version")
        return draft + file.path + (version.isEmpty ? "" : " · " + version.prefix(7))
    }
}
