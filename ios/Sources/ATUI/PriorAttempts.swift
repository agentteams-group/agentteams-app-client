import SwiftUI
import ATCore

struct PriorAttempts: View {
    let store: AppStore
    let task: BoardTask
    let attempts: [TaskAttempt]
    let history: [String:[String:JSONValue]]
    @State private var expanded = false

    var body: some View {
        if !attempts.isEmpty {
            Button { expanded.toggle() } label: {
                HStack {
                    Text("历史执行 · \(attempts.count)").font(.bar)
                    Spacer()
                    Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.meta)
                }.frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                ForEach(attempts) { attempt in
                    AttemptButton(store:store,task:task,attempt:attempt,cached:history[attempt.id]) {
                        HStack {
                            VStack(alignment:.leading,spacing:3) {
                                Text(attempt.title).multilineTextAlignment(.leading)
                                Text(attempt.assignee + " · " + attempt.id.prefix(13)).font(.meta).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            Status(value:attempt.status)
                            Image(systemName:"chevron.right").font(.meta)
                        }.frame(minHeight:44)
                    }.accessibilityIdentifier("attempt.link")
                }
                Divider()
            }
        }
    }
}

struct AttemptButton<Label: View>: View {
    let store: AppStore
    let task: BoardTask
    let attempt: TaskAttempt
    let cached: [String:JSONValue]?
    @ViewBuilder let label: () -> Label
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .sheet(isPresented:$presented) {
                NavigationStack {
                    AttemptDetails(store:store,task:task,attempt:attempt,cached:cached)
                        .toolbar { Button("完成") { presented = false } }
                }.font(.copy)
            }
    }
}

private struct AttemptDetails: View {
    let store: AppStore
    let task: BoardTask
    let attempt: TaskAttempt
    let cached: [String:JSONValue]?
    @State private var meta: [String:JSONValue]?
    @State private var files: [WorkspaceFile]?
    @State private var failure: String?
    @State private var retry = 0
    @State private var fullNote = false

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:9) {
                Text(attempt.title).font(.bar)
                Text(attempt.id).font(.meta.monospaced()).textSelection(.enabled).accessibilityIdentifier("attempt.id")
                if let meta, let review = meta["review"]?.object {
                    Text("执行人 · " + attempt.assignee).foregroundStyle(Color.muted)
                    Divider()
                    Text(attempt.status == "revision" ? "验收未通过 · 要求返工" : "验收未通过 · 阻塞")
                        .font(.bar).foregroundStyle(Color.waiting)
                    if let reviewer = review["reviewer"]?.string {
                        Text("验收人 · " + reviewer).foregroundStyle(Color.muted)
                    }
                    if let note = review["note"]?.string, !note.isEmpty {
                        let long = note.prefix(181).count > 180 || note.prefix(180).filter(\.isNewline).count >= 5
                        Text(note).lineLimit(long && !fullNote ? 5 : nil).textSelection(.enabled)
                        if long {
                            Button(fullNote ? "收起" : "展开验收意见") { fullNote.toggle() }
                                .buttonStyle(ActionStyle(primary:false))
                        }
                    }
                    if let summary = meta["summary"]?.string, !summary.isEmpty {
                        DisclosureGroup { MarkdownContent(source:summary).textSelection(.enabled) }
                        label: { Text("原执行结果").frame(minHeight:44) }
                    }
                    let events = TaskEvent.timeline(root:meta,nodes:[:])
                    DisclosureGroup {
                        ForEach(events) { event in
                            VStack(alignment:.leading,spacing:3) {
                                Text(event.label).font(.bar)
                                Text(event.date,format:.dateTime.month().day().hour().minute().second()).font(.meta)
                                if let actor = event.actor { Text(actor).font(.meta).foregroundStyle(Color.muted) }
                                if let note = event.note { Text(note).textSelection(.enabled) }
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4)
                        }
                    } label: { Text("执行事件 · \(events.count)").frame(minHeight:44) }
                }
                if let files {
                    Divider()
                    Text("节点产物 · \(files.count)").font(.bar)
                    if files.isEmpty { Text("暂无节点产物").foregroundStyle(Color.muted) }
                    ForEach(files) { file in FileRow(store:store,file:file) }
                } else if let failure {
                    ErrorBanner(text:failure)
                    Button("重试") { retry += 1 }.buttonStyle(ActionStyle(primary:false))
                } else { ProgressView() }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
        }.background(Color.surface).detailBar("历史执行")
        .task(id:retry) {
            guard let s = store.session else { return }
            failure = nil
            do {
                let fields: [String:JSONValue]
                if let cached { fields = cached }
                else { fields = try await store.api.taskMetadata(s,task:task,node:attempt.id) }
                guard !Task.isCancelled, s.id == store.session?.id else { return }
                guard attempt.matches(fields,task:task) else { throw APIError.invalidResponse }
                meta = fields
                let list = try await store.api.detail(ArtifactList.self,s,task:task,part:"files",node:attempt.id)
                guard !Task.isCancelled, s.id == store.session?.id else { return }
                let artifacts = list.files ?? []
                guard artifacts.allSatisfy({ ($0.taskId ?? attempt.id) == attempt.id }) else { throw APIError.invalidResponse }
                files = artifacts.map { $0.file(task:attempt.id,team:task.teamID) }
            } catch {
                if !Task.isCancelled, s.id == store.session?.id { failure = connectionMessage(error) }
            }
        }
    }
}
