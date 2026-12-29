#if os(iOS)
import SwiftUI
import ATCore

private struct PersistSymbol: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene

    var body: some View {
        let moving = active && !reduceMotion && scene == .active
        TimelineView(.animation(minimumInterval:1.0/24,paused:!moving)) { timeline in
            let phase = moving ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:5) / 5 : 0
            ZStack {
                Image(systemName:"arrow.triangle.2.circlepath")
                    .font(.system(size:18,weight:.semibold))
                    .rotationEffect(.degrees(phase * 360))
                Circle().frame(width:5,height:5).scaleEffect(1 + 0.16 * sin(phase * 2 * .pi))
            }
        }
        .frame(width:24,height:24)
        .accessibilityHidden(true)
    }
}

struct RoomPersistControl: View {
    let store: AppStore
    let roomID: String

    var body: some View {
        let records = store.taskIndex.filter {
            $0.task_kind == "main" && TaskRecord.collaborationRoom($0.room_id,source:$0.source_room_id) == roomID &&
                !["completed","cancelled","revision"].contains($0.status ?? "")
        }
        if records.count == 1, let record = records.first,
           let task = TaskRecord.merge(records,workflow:[]).first {
            PersistChip(store:store,task:task,record:record).id(task.id)
        }
    }
}

private struct PersistChip: View {
    let store: AppStore
    let task: BoardTask
    let record: TaskRecord
    @Environment(\.colorScheme) private var scheme
    @State private var snapshot: TaskSnapshot.Detail?
    @State private var showing = false
    @State private var failed = false
    @Environment(\.scenePhase) private var scene
    private struct RefreshKey: Equatable {
        let scene: ScenePhase
        let showing: Bool
    }

    private var watch: TaskPersist? { snapshot == nil ? record.persist : snapshot?.persist }
    private var status: String { snapshot?.status ?? task.status }
    private var paused: Bool { status == "blocked" || status == "paused" || watch?.paused == true }
    private var label: String {
        if failed { return "刷新失败" }
        if watch?.paused == true { return watch?.progress ?? "已暂停" }
        if paused { return "已暂停" }
        return watch?.progress ?? ""
    }

    var body: some View {
        let inactive = failed || paused || watch?.state == "unavailable" || watch?.state == "usage_unavailable"
        let color = inactive ? (scheme == .dark ? Color.orange : Color(red:0.57,green:0.30,blue:0.02))
            : (scheme == .dark ? Color.mint : Color(red:0.02,green:0.40,blue:0.29))
        HStack {
            if watch != nil, !["completed","cancelled","revision"].contains(status) {
                Button { showing = true } label: {
                    HStack(spacing:6) {
                        PersistSymbol(active:!inactive)
                        Text("持续模式").font(.subheadline.weight(.medium))
                        Text("· " + label).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                        Image(systemName:"chevron.right").font(.caption2.bold()).opacity(0.7)
                    }
                    .foregroundStyle(color).padding(.leading,9).padding(.trailing,12).padding(.vertical,4)
                    .background((inactive ? Color.orange : Color.mint).opacity(scheme == .dark ? 0.15 : 0.11),in:Capsule())
                    .frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityIdentifier("chat.persist")
                Spacer()
            }
        }.fixedSize(horizontal:false,vertical:true)
        .sheet(isPresented:$showing) {
            ScrollView {
                PersistControls(store:store,task:task,snapshot:$snapshot,initialWatch:record.persist)
                    .padding(.horizontal,16).padding(.top,24)
            }
            .presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
        }
        .task(id:RefreshKey(scene:scene,showing:showing)) {
            guard !showing, scene == .active, let session = store.session else { return }
            while !Task.isCancelled {
                do {
                    let current = try await store.api.detail(TaskSnapshot.self,session,task:task).task
                    guard !Task.isCancelled, session.id == store.session?.id else { return }
                    guard current.matches(task) else { throw APIError.invalidResponse }
                    snapshot = current
                    failed = false
                    if ["completed","cancelled","revision"].contains(status) { return }
                } catch { if !Task.isCancelled { failed = true } }
                do { try await Task.sleep(for:.seconds(watch == nil ? 15 : 5)) } catch { return }
            }
        }
    }
}

struct PersistControls: View {
    let store: AppStore
    let task: BoardTask
    @Binding var snapshot: TaskSnapshot.Detail?
    var initialWatch: TaskPersist? = nil
    @Environment(\.scenePhase) private var scene
    @State private var editing = false
    @State private var target = ""
    @State private var limits = PersistDraft()
    @State private var saving = false
    @State private var failure: String?
    @State private var stale = false

    private var canManage: Bool {
        guard let profile = store.profile, let user = store.session?.userID,
              !["completed","cancelled","revision","blocked"].contains(snapshot?.status ?? task.status),
              !store.readOnly.contains(snapshot?.roomId ?? task.roomID ?? "") else { return false }
        return task.mayManageTask(profile:profile,userID:user,teams:store.teams)
    }

    private var watch: TaskPersist? { snapshot == nil ? initialWatch : snapshot?.persist }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                if let watch {
                    PersistSymbol(active:!stale && !watch.paused && snapshot?.status != "blocked" &&
                        !["unavailable","usage_unavailable"].contains(watch.state))
                }
                Text("持续模式").font(.bar)
                Spacer()
                if saving { ProgressView() }
                if !canManage {
                    Text(watch == nil ? "未开启" : watch?.paused == true ? "已暂停" : "已开启").font(.meta)
                } else if watch != nil {
                    Button(watch?.paused == true ? "关闭并解除暂停" : "关闭",role:.destructive) { save("off") }.frame(minHeight:44)
                } else {
                    Button(editing ? "收起" : "设置") { editing.toggle() }.frame(minHeight:44)
                }
            }
            if let watch {
                Text(snapshot?.status == "blocked" ? "已暂停" : watch.progress).font(.copy)
                if let goal = watch.goal, !goal.isEmpty {
                    Text(goal).font(.meta).foregroundStyle(Color.muted).textSelection(.enabled)
                }
                if !watch.limitsSummary.isEmpty { Text(watch.limitsSummary).font(.meta) }
                if watch.paused && snapshot?.status != "blocked" {
                    Text("暂不派发新步骤。进行中的步骤仍可提交结果。关闭持续模式会解除暂停并移除限制。").font(.meta)
                    if canManage { settings }
                } else if watch.state == "usage_unavailable" {
                    Text("暂时无法核实 Token 用量。请检查 Langfuse 上报，系统会自动重试。").font(.meta)
                } else if let stamp = watch.checkedAt, let date = try? Date(stamp,strategy:.iso8601) {
                    Text("最近巡检回报 \(date.formatted(date:.abbreviated,time:.standard))").font(.meta).foregroundStyle(Color.muted)
                    if Date().timeIntervalSince(date) > 120 {
                        Text("超过两分钟没有新回报，请确认 Leader 是否在线。").font(.meta).foregroundStyle(.orange)
                    }
                }
            } else if editing && canManage {
                Text("Leader 根据目标持续跟进，达标后停止巡检。关闭后保留任务进度。").font(.meta)
                TextField("目标与验收条件（留空沿用任务目标）",text:$target,axis:.vertical)
                    .lineLimit(2...5).textFieldStyle(.roundedBorder)
                settings
            }
            if let failure { ErrorBanner(text:failure) }
            if stale { Text("状态刷新失败，将自动重试").font(.meta).foregroundStyle(.orange) }
        }
        .disabled(saving).padding(5).panel()
        .onChange(of:watch?.generation) {
            limits = PersistDraft()
            failure = nil
            editing = false
        }
        .task(id:scene) {
            guard scene == .active, let session = store.session else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(watch == nil ? 15 : 5)) } catch { return }
                guard !saving, store.session?.id == session.id else { continue }
                let generation = watch?.generation
                do {
                    let value = try await store.api.detail(TaskSnapshot.self,session,task:task).task
                    guard !Task.isCancelled, !saving, generation == watch?.generation,
                          store.session?.id == session.id else { continue }
                    guard value.matches(task) else { throw APIError.invalidResponse }
                    stale = false
                    snapshot = value
                } catch { if !Task.isCancelled { stale = true } }
            }
        }
    }

    @ViewBuilder private var settings: some View {
        let expired = watch?.needsDeadline == true
        if !expired { Toggle("设置截止时间",isOn:$limits.limitTime) }
        if expired || limits.limitTime {
            DatePicker("截止时间",selection:$limits.deadline,in:Date()...,displayedComponents:[.date,.hourAndMinute])
        }
        TextField(watch?.state == "budget_reached" ? "新的 Token 总预算（必填）" : "Token 总预算（选填）",text:$limits.budget)
            .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
        Text(watch == nil ? "设置预算需启用 Langfuse 用量上报。" : "恢复时沿用原目标和已用额度，未修改的限制保留。").font(.meta)
        Button(watch == nil ? "开启持续模式" : "恢复任务") { save("follow_up") }.buttonStyle(ActionStyle(primary:true))
    }

    private func save(_ mode: String) {
        guard let session = store.session, canManage, !saving else { return }
        saving = true
        failure = nil
        let current = watch
        let draft = limits
        let goal = target.trimmingCharacters(in:.whitespacesAndNewlines)
        Task {
            defer { saving = false }
            do {
                let updated = try await store.api.setPersist(session,task:task,mode:mode,goal:goal,current:current,
                    deadline:mode == "off" ? nil : draft.selectedDeadline(current),
                    maxTokens:mode == "off" ? nil : try draft.tokens())
                guard session.id == store.session?.id else { return }
                snapshot = updated
                if let index = store.taskIndex.firstIndex(where:{ $0.task_id == task.taskID && task.belongsToSameProject(as:$0) }),
                   !["completed","cancelled","blocked","revision"].contains(store.taskIndex[index].status ?? "") {
                    store.taskIndex[index].status = updated.status
                    store.taskIndex[index].persist = updated.persist
                    store.tasks = TaskRecord.merge(store.taskIndex,workflow:store.tasks.filter { !$0.projectID.isEmpty })
                }
                limits = PersistDraft()
                editing = false
                stale = false
                target = ""
            } catch { failure = error.localizedDescription }
        }
    }
}
#endif
