import SwiftUI
import ATCore

struct MediaReview: View {
    let store: Workspace
    let context: TaskWorkspaceContext
    let children: [WorkItemRecord]
    let layout: FilmLayout
    let jump: FilmJump?
    let focus: Bool
    let slideJump: SlideJump?
    let musicJump: MusicJump?
    @State private var catalogs: [String:[WorkFile]] = [:]
    @State private var loaded: [String:String] = [:]
    @State private var refresh = 0
    @State private var loading = true
    @State private var revision = 0
    @State private var ready = false
    @State private var failed = false

    private var tasks: [WorkItemRecord] {
        let current = store.records.first { $0.id == context.item.id } ?? context.item
        return [current] + children.filter { !$0.workflowNode && !$0.key.isEmpty && $0.id != current.id }
    }
    private var files: [WorkFile] {
        var seen = Set<String>()
        return tasks.flatMap { catalogs[$0.id] ?? [] }.filter { file in
            guard context.kind.accepts(file),case .task(_,let entry) = file.source,
                  entry.text("kind") != "input" else { return false }
            return seen.insert(file.id).inserted
        }
    }

    private func watches(_ task:WorkItemRecord) -> Bool {
        task.stage == "进行中" || ["assigned","revision","in_progress"].contains(task.status)
    }

    var body: some View {
        let choices = ready ? files : []
        let sources = tasks.flatMap { catalogs[$0.id] ?? [] }
        Group {
            if context.kind == .music {
                MusicReview(store:store,room:context.room,files:choices,preferred:preferred(choices),
                            jump:musicJump,loading:loading,failed:failed,refresh:{ refresh += 1 })
            } else if context.kind == .video {
                FilmReview(store:store,room:context.room,files:choices,preferred:preferred(choices),layout:layout,
                           jump:jump,loading:loading,failed:failed,refresh:{ refresh += 1 },
                           sources:sources.filter { $0.type == "md" || $0.path == "preview/current.json" })
            } else {
                SlideReview(store:store,room:context.room,files:choices,preferred:preferred(choices),
                            locators:sources.filter { $0.path == "preview/current.json" },focus:focus,
                            jump:slideJump,loading:loading,failed:failed,refresh:{ refresh += 1 })
            }
        }
        .task(id:tasks.contains(where:watches)) {
            guard tasks.contains(where:watches) else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(context.kind == .ppt ? 2 : 20)) } catch { return }
                if !loading && NSApp.isActive { revision += 1 }
            }
        }
        .task(id:[String(refresh),String(revision)] + tasks.map { $0.id + "/" + $0.status }) {
            guard let session = store.session else { return }
            loading = true
            failed = false
            defer { if !Task.isCancelled { loading = false; ready = true } }
            for task in tasks {
                let key = "\(refresh)/\(task.status)/" + (watches(task) ? String(revision) : "")
                if loaded[task.id] == key { continue }
                if task.id == context.item.id && refresh == 0 && revision == 0 && task.status == context.item.status && !context.files.isEmpty {
                    catalogs[task.id] = context.files
                } else {
                    do {
                        let list = try await store.api.outputs(session,task:task)
                        guard !Task.isCancelled, store.session?.id == session.id else { return }
                        let next = list.filter(context.kind.includesSource)
                        if catalogs[task.id]?.map(\.id) != next.map(\.id) || loaded[task.id]?.hasPrefix("\(refresh)/\(task.status)/") != true {
                            catalogs[task.id] = next
                        }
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
                guard case .task(let node,let entry) = file.source else { return false }
                return file.path == final.text("name") && entry.text("version") == final.text("version")
                    && (final.text("taskId").isEmpty || node.key == final.text("taskId"))
                    && (final.text("artifactId").isEmpty || entry.text("artifactId") == final.text("artifactId"))
            }) { return match }
        }
        return files.first { !$0.path.contains("/") } ?? files.first
    }
}

// Reuse the room's execution events. An active tool is not proof of a published revision.
struct ReviewActivity: View {
    let store: Workspace
    let room: ChatRoom

    var body: some View {
        if store.hydrated.contains(room.id) {
            let active = Execution.active(room,user:store.user,agents:store.agentIDs)
            VStack(alignment:.trailing,spacing:6) {
                ForEach(active,id:\.agent) { run in
                    let name = String(run.agent.dropFirst().prefix { $0 != ":" })
                    let tool = currentTool(run)
                    HStack(spacing:6) {
                        Avatar(store:store,name:name,pictures:[store.portrait(run.agent,in:room)],size:22)
                        Text(name + " · " + (tool ?? "任务执行中")).font(.caption).lineLimit(1)
                    }.padding(5).background(.regularMaterial,in:Capsule())
                        .overlay(Capsule().stroke(Color.tabIndicator)).fixedSize()
                }
            }.allowsHitTesting(false)
        }
    }

    private func currentTool(_ run:Execution) -> String? {
        guard let feed = store.feeds[room.id],let anchor = feed.controlAnchor(run),
              let tools = feed.process[anchor] else { return nil }
        for block in tools.reversed() {
            let tool = ToolActivity(block,index:0)
            if tool.call && tool.running { return tool.title }
        }
        return nil
    }
}
