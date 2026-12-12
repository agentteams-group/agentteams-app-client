import SwiftUI
import ATCore

struct TaskEventList: View {
    let store: AppStore
    let task: BoardTask
    let root: [String:JSONValue]
    let nodes: [TaskNode]
    @Binding var selected: TaskNode?
    @State private var events: [TaskEvent] = []
    @State private var history: [String:[String:JSONValue]] = [:]
    @State private var failed = Set<String>()
    @State private var loading = true
    @State private var retry = 0

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("任务事件 · \(events.count)").font(.bar)
                if loading { ProgressView().controlSize(.small) }
                Spacer()
                Text("最新在前").font(.meta).foregroundStyle(Color.muted)
            }
            if !failed.isEmpty {
                HStack {
                    Text("\(failed.count) 个节点的事件读取失败").foregroundStyle(Color.waiting)
                    Button("重试") { retry += 1 }.buttonStyle(ActionStyle(primary:false)).disabled(loading)
                }
            }
            if events.isEmpty && !loading { Text("暂无已记录的任务事件").foregroundStyle(Color.muted) }
            LazyVStack(alignment:.leading,spacing:0) {
                ForEach(events) { event in
                    HStack(alignment:.top,spacing:10) {
                        Circle().fill(Color.surface).strokeBorder(Color.muted,lineWidth:1.5)
                            .frame(width:9,height:9).padding(.top,4)
                        VStack(alignment:.leading,spacing:3) {
                            HStack(alignment:.firstTextBaseline) {
                                Text(event.label).font(.bar)
                                Spacer()
                                Text(event.date,format:.dateTime.month().day().hour().minute().second())
                                    .font(.meta).foregroundStyle(Color.muted)
                            }
                            if let actor = event.actor, !actor.isEmpty { Text(actor).font(.meta).foregroundStyle(Color.muted) }
                            if let note = event.note, !note.isEmpty { Text(note).textSelection(.enabled) }
                            if let id = event.nodeID, let node = nodes.first(where:{ $0.taskId == id }) {
                                Button { selected = node } label: {
                                    HStack {
                                        Text(node.title ?? node.id).lineLimit(2).multilineTextAlignment(.leading)
                                        Image(systemName:"chevron.right")
                                    }.font(.meta).frame(minHeight:44)
                                }.buttonStyle(.plain)
                            }
                        }.padding(.bottom,event.nodeID == nil ? 14 : 4)
                    }
                }
            }.background(alignment:.leading) { Color.line.frame(width:1).padding(.leading,4).padding(.top,8) }
        }.task(id:retry) { await load() }
    }

    private func load() async {
        guard let session = store.session else { return }
        loading = true
        defer { loading = false }
        events = TaskEvent.timeline(root:root,nodes:history)
        for node in nodes where retry == 0 || failed.contains(node.taskId) {
            guard !Task.isCancelled, session.id == store.session?.id else { return }
            do {
                let fields = try await store.api.detail([String:JSONValue].self,session,task:task,part:"meta",node:node.taskId)
                guard fields["task_id"]?.string.map({ $0 == node.taskId }) ?? true,
                      fields["team_id"]?.string.map({ $0 == task.teamID }) ?? true else { throw APIError.invalidResponse }
                history[node.taskId] = fields
                failed.remove(node.taskId)
            } catch APIError.http(404, _) { failed.remove(node.taskId) }
            catch { if !Task.isCancelled { failed.insert(node.taskId) } }
        }
        events = TaskEvent.timeline(root:root,nodes:history)
    }
}
