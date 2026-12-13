import SwiftUI
import ATCore

struct TaskEventList: View {
    @Environment(\.dynamicTypeSize) private var size
    let store: AppStore
    let task: BoardTask
    let root: [String:JSONValue]
    let nodes: [TaskNode]
    @Binding var selected: TaskNode?
    @State private var events: [TaskEvent] = []
    @State private var history: [String:[String:JSONValue]] = [:]
    let attempts: [TaskAttempt]
    private var failed: Set<String> { Set(nodes.map(\.taskId)).union(attempts.map(\.id)).subtracting(history.keys) }
    @State private var loading = true
    @State private var retry = 0

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            let line = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:3)) : AnyLayout(HStackLayout())
            line {
                Text("任务事件 · \(events.count)").font(.bar)
                if loading { ProgressView().controlSize(.small) }
                if !size.isAccessibilitySize { Spacer() }
                Text("最新在前").font(.meta).foregroundStyle(Color.muted)
            }
            PriorAttempts(store:store,task:task,attempts:attempts,history:history)
            if !loading && !failed.isEmpty {
                line {
                    Text("\(failed.count) 个节点暂无可读事件记录").foregroundStyle(Color.waiting)
                    Button("重试节点事件") { retry += 1 }.buttonStyle(ActionStyle(primary:false))
                }
            }
            if events.isEmpty && !loading && failed.isEmpty { Text("暂无已记录的任务事件").foregroundStyle(Color.muted) }
            LazyVStack(alignment:.leading,spacing:0) {
                ForEach(events) { event in
                    HStack(alignment:.top,spacing:10) {
                        Circle().fill(Color.surface).strokeBorder(Color.muted,lineWidth:1.5)
                            .frame(width:9,height:9).padding(.top,4)
                        VStack(alignment:.leading,spacing:3) {
                            line {
                                Text(event.label).font(.bar)
                                if !size.isAccessibilitySize { Spacer() }
                                Text(event.date,format:.dateTime.month().day().hour().minute().second())
                                    .font(.meta).foregroundStyle(Color.muted)
                            }
                            if let actor = event.actor, !actor.isEmpty { Text(actor).font(.meta).foregroundStyle(Color.muted) }
                            if let note = event.note, !note.isEmpty { Text(note).textSelection(.enabled) }
                            if let id = event.nodeID, let node = nodes.first(where:{ $0.taskId == id }) {
                                Button { selected = node } label: {
                                    HStack {
                                        Text(node.title ?? node.id).lineLimit(size.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                                        Image(systemName:"chevron.right")
                                    }.font(.meta).frame(minHeight:44)
                                }.buttonStyle(.plain).accessibilityIdentifier("event.node")
                            } else if let id = event.nodeID, let attempt = attempts.first(where:{ $0.id == id }) {
                                NavigationLink {
                                    AttemptDetails(store:store,task:task,attempt:attempt,cached:history[id])
                                } label: {
                                    Label("历史执行 · " + id.prefix(13),systemImage:"clock.arrow.circlepath")
                                        .font(.meta).frame(minHeight:44)
                                }.buttonStyle(.plain).accessibilityIdentifier("event.attempt")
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
        events = TaskEvent.timeline(root:root,nodes:history)
        let result = await store.api.nodeHistory(session,task:task,ids:Array(failed),attempts:attempts)
        guard !Task.isCancelled, session.id == store.session?.id else { return }
        history.merge(result) { _, new in new }
        events = TaskEvent.timeline(root:root,nodes:history)
        loading = false
    }
}
