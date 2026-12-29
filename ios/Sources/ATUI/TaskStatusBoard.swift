import SwiftUI
import ATCore

struct BoardDates: Equatable {
    var created: Date?
    var finished: Date?

    func elapsed(stage: TaskStage, now:Date) -> String? {
        guard let created, let end = stage == .active ? now : finished, end >= created else { return nil }
        let seconds = Int(end.timeIntervalSince(created))
        if seconds >= 3600 { return String(format:"%d:%02d:%02d",seconds/3600,seconds/60%60,seconds%60) }
        return String(format:"%d分%02d秒",seconds/60,seconds%60)
    }

    static func detail(_ meta:[String:JSONValue], stage:TaskStage) -> Self {
        var end:Date?
        switch stage {
        case .review: end = TaskEvent.date(meta["submitted_at"])
        case .cancelled: end = TaskEvent.date(meta["cancelled_at"]) ?? TaskEvent.date(meta["completed_at"])
        case .completed: end = TaskEvent.date(meta["completed_at"])
        case .blocked: end = TaskEvent.date(meta["blocked_at"])
        default: break
        }
        if end == nil, stage.needsEndDate, case .array(let history) = meta["history"] {
            end = history.reversed().compactMap { item -> Date? in
                guard let event = item.object, let to = event["to"]?.string,
                      event["from"]?.string != to, TaskStage(status:to) == stage else { return nil }
                return TaskEvent.date(event["ts"])
            }.first
        }
        return Self(created:TaskEvent.date(meta["created_at"]),finished:end)
    }
}

private struct SelectedTile: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let anchor = nextValue() { value = anchor }
    }
}

struct BoardPress: ViewModifier {
    let store: AppStore
    let task: BoardTask
    @Binding var selection: String?

    func body(content: Content) -> some View {
        let selected = selection == task.id
        content
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius:12).fill(Color.tabIndicator.opacity(0.06))
                        .stroke(Color.tabIndicator,lineWidth:1.3)
                }
            }
            .contentShape(Rectangle())
            .gesture(LongPressGesture(minimumDuration:0.45).exclusively(before:TapGesture()).onEnded { gesture in
                switch gesture {
                case .first: selection = task.id
                case .second: store.path.append(.task(task.id))
                }
            })
            .accessibilityElement(children:.combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { store.path.append(.task(task.id)) }
            .accessibilityAction(named:"任务操作") { selection = task.id }
            .anchorPreference(key:SelectedTile.self,value:.bounds) { selected ? $0 : nil }
    }
}

struct BoardMenu: ViewModifier {
    let store: AppStore
    @Binding var selection: String?
    @State private var barSize = CGSize(width:236,height:44)

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(SelectedTile.self) { anchor in
                if let anchor, let selection, let task = store.tasks.first(where:{ $0.id == selection }) {
                    GeometryReader { geo in
                        let rect = geo[anchor]
                        let above = rect.maxY + barSize.height + 14 > geo.size.height
                        let half = barSize.width / 2
                        let x = min(geo.size.width - half - 12,max(half + 12,rect.midX))
                        let main = store.taskIndex.contains { task.belongsToSameProject(as:$0) && $0.task_id == task.taskID && $0.task_kind == "main" }
                        Color.clear.contentShape(Rectangle()).onTapGesture { self.selection = nil }
                        TaskActions(store:store,room:task.roomID,name:task.title,task:task,main:main,
                                    closeBar:{ self.selection = nil })
                            .id(task.id)
                            .frame(maxWidth:geo.size.width-24)
                            .fixedSize(horizontal:true,vertical:false)
                            .onGeometryChange(for:CGSize.self) { $0.size } action: { barSize = $0 }
                            .background(Color.surface,in:RoundedRectangle(cornerRadius:13))
                            .background(alignment:above ? .bottom : .top) {
                                Rectangle().fill(Color.surface).frame(width:14,height:14)
                                    .rotationEffect(.degrees(45)).offset(x:rect.midX-x,y:above ? 6 : -6)
                            }
                            .shadow(color:.black.opacity(0.15),radius:9,y:3)
                            .position(x:x,y:above ? rect.minY-12-barSize.height/2 : rect.maxY+12+barSize.height/2)
                    }
                }
            }
            .onChange(of:store.board.search) { selection = nil }
            .onChange(of:store.selectedTab) { selection = nil }
            .onDisappear { selection = nil }
            .onChange(of:store.board.byProject) { selection = nil }
            .onChange(of:store.board.constraint) { selection = nil }
    }
}

struct TaskStatusBoard: View {
    @Binding var selection: String?
    let store: AppStore
    let listing: TaskBoardListing
    let emptyMessage: String
    @Environment(\.dynamicTypeSize) private var size
    @State private var heights = [String:CGFloat]()
    private var groups:[TaskBoardListing.Group] { listing.groups }
    private var columns:Int { size.isAccessibilitySize ? 1 : size >= .xxLarge ? 2 : 3 }

    var body: some View {
        VStack(spacing:0) {
            GeometryReader { viewport in
                let bonus = extraRows(height:viewport.size.height)
                ScrollView {
                    VStack(spacing:6) {
                        if groups.isEmpty { Text(emptyMessage).foregroundStyle(Color.muted).padding() }
                        ForEach(groups) { group in
                            section(group,limit:columns * (bonus.contains(group.id) ? 2 : 1))
                        }
                    }.padding(.horizontal,14).padding(.bottom,12)
                }.refreshable { await store.refresh() }
            }
            if store.board.search.isEmpty && store.board.constraint == nil && store.boardError == nil && store.taskIndexComplete {
                emptyStages(TaskStage.boardOrder.filter { stage in
                    stage != .unknown && !groups.contains { $0.title == stage.rawValue }
                })
            }
        }.background(Color.paired(0xF6F7F8,0x17181C))

    }

    private func extraRows(height:CGFloat) -> Set<String> {
        guard !size.isAccessibilitySize, groups.allSatisfy({ heights[$0.id] != nil }) else { return [] }
        var available = height - 12 - CGFloat(max(0,groups.count - 1))*6
        for group in groups { available -= 44 + (heights[group.id] ?? 0) }
        var result = Set<String>()
        for group in groups where group.rows.count > columns {
            let needed = (heights[group.id] ?? 0) + 9
            if available >= needed {
                result.insert(group.id)
                available -= needed
            }
        }
        return result
    }

    @ViewBuilder private func emptyStages(_ empty:[TaskStage]) -> some View {
        if !empty.isEmpty {
            let count = size.isAccessibilitySize ? 2 : (empty.count > 4 ? 3 : empty.count)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:0),count:count),spacing:12) {
                ForEach(empty,id:\.rawValue) { stage in
                    HStack(spacing:4) {
                        Image(systemName:stage.boardSymbol).font(.system(size:12,weight:.medium)).foregroundStyle(stage.boardTint)
                        Text(stage.rawValue).font(.meta)
                        Text("0").font(.system(.footnote,design:.rounded,weight:.semibold)).monospacedDigit()
                    }.foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.78)
                    .frame(maxWidth:.infinity)
                    .accessibilityElement(children:.combine)
                }
            }.padding(.vertical,14)
                .background(Color.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:12).stroke(Color.line,lineWidth:0.6))
                .padding(.horizontal,14).padding(.vertical,10)
        }
    }

    private func section(_ group:TaskBoardListing.Group,limit:Int) -> some View {
        let rows = store.reversed ? Array(group.rows.reversed()) : group.rows
        let stage = rows[0].stage
        let scrollHeight = rows.count > limit ? heights[group.id] : nil
        let n = min(columns,rows.count)
        return VStack(spacing:0) {
            HStack(spacing:6) {
                Image(systemName:stage.boardSymbol).foregroundStyle(stage.boardTint)
                Text(group.title).font(.section).accessibilityAddTraits(.isHeader)
                Text(String(rows.count)).monospacedDigit().foregroundStyle(Color.muted)
                Spacer()
            }.frame(minHeight:44)
            let grid = LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:n),spacing:9) {
                ForEach(rows.prefix(scrollHeight == nil ? limit : rows.count)) { task in
                    BoardTile(store:store,task:task,mini:n > 1,index:listing.datesByID[task.id] ?? BoardDates())
                    .modifier(BoardPress(store:store,task:task,selection:$selection))
                    .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { h in
                        if task.id == rows.first?.id { heights[group.id] = h }
                    }
                }
            }
            if let height = scrollHeight {
                ScrollView {
                    grid
                }
                .frame(height:limit > columns ? 2 * height + 9 : height)
                .scrollIndicatorsFlash(onAppear:true)
                .accessibilityIdentifier("board.scroll." + group.id)
            } else {
                grid
            }
        }
    }
}

extension TaskStage {
    static let boardOrder: [TaskStage] = [.paused,.blocked,.review,.active,.pending,.completed,.cancelled,.unknown]
    var needsEndDate: Bool { self == .completed || self == .blocked || self == .cancelled || self == .review }
    var boardSymbol: String {
        switch self {
        case .blocked: "nosign"
        case .paused: "pause.circle"
        case .review: "clock"
        case .active: "circle.lefthalf.filled"
        case .pending: "circle.dashed"
        case .completed: "checkmark.circle"
        case .cancelled: "xmark.circle"
        case .unknown: "questionmark.circle"
        }
    }
    var boardTint: Color {
        switch self {
        case .blocked: .paired(0xB63732,0xFF9186)
        case .review,.paused: .paired(0xCE840A,0xF1BA59)
        case .active: .paired(0x337AB8,0x89BEFF)
        case .completed: .rgb(0x29CA65)
        case .pending: .muted
        default: .muted
        }
    }
}

private struct BoardTile: View {
    let store:AppStore
    let task:BoardTask
    let mini:Bool
    let index:BoardDates
    @State private var detail = BoardDates()
    private var dates:BoardDates {
        BoardDates(created:index.created ?? detail.created,finished:index.finished ?? detail.finished)
    }
    private static let formatter:DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()
    private var stamp:some View {
        Text(dates.created.map { "创建 " + Self.formatter.string(from:$0) } ?? "创建时间未知")
            .font(mini ? .system(size:10.5) : .meta).foregroundStyle(Color.muted).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.8)
    }

    private var timing:some View {
        TimelineView(.animation(minimumInterval:1,paused:task.stage != .active)) { context in
            HStack(spacing:3) {
                Text(task.stage == .active ? "已用" : "耗时").foregroundStyle(Color.muted)
                Text(dates.elapsed(stage:task.stage,now:context.date) ?? "—").monospacedDigit()
            }.font(mini ? .system(size:12,weight:.medium) : .copy).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    var body:some View {
        let shape = RoundedRectangle(cornerRadius:mini ? 12 : 14,style:.continuous)
        let progress = store.taskProgress[task.id]
        let team = task.teamID.flatMap { $0.isEmpty ? nil : $0 }
        VStack(alignment:.leading,spacing:mini ? 8 : 10) {
            HStack(spacing:4) {
                Image(systemName:team == nil ? "person" : "person.2")
                Text(team ?? task.assignee).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength:0)
                if !mini { stamp }
            }.font(mini ? .system(size:11) : .meta).foregroundStyle(Color.muted)
            Text(task.title).font(mini ? .system(.footnote,weight:.medium) : .section)
                .lineSpacing(2).multilineTextAlignment(.leading)
                .lineLimit(mini ? 3 : 4,reservesSpace:mini)
                .frame(maxWidth:.infinity,alignment:.leading)
            if task.stage == .blocked || task.status == "revision" {
                Text(progress?.step(parent:task.status) ?? TaskStage.label(task.status))
                    .font(.meta).lineLimit(1).foregroundStyle(task.stage.boardTint)
            }
            VStack(alignment:.leading,spacing:6) {
                if let p = progress, p.total > 0 {
                    ProgressView(value:Double(p.completed),total:Double(p.total)).tint(Color.rgb(0x19B768))
                        .progressViewStyle(.linear)
                }
                HStack(spacing:3) {
                    if let p = progress, p.total > 0 {
                        Text("子任务")
                        if mini { Spacer(minLength:0) }
                        Text("\(p.completed)/\(p.total)").monospacedDigit()
                        if !mini { Text("· \(Int((Double(p.completed)*100/Double(p.total)).rounded()))%") }
                    } else {
                        Text(task.assignee).lineLimit(1)
                    }
                    if !mini { Spacer(); timing }
                }.font(mini ? .system(size:11) : .copy).foregroundStyle(Color.muted)
                if mini { timing; stamp }
            }
        }
        .padding(mini ? 10 : 14)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(shape.fill(Color.surface).shadow(color:.black.opacity(0.045),radius:3,y:2))
        .overlay(shape.stroke(Color.line,lineWidth:0.7)).contentShape(shape)
        .task(id:task.status) {
            detail = BoardDates()
            guard let session = store.session,
                  index.created == nil || (task.stage.needsEndDate && index.finished == nil),
                  let meta = try? await store.api.taskMetadata(session,task:task),
                  !Task.isCancelled, store.session?.id == session.id else { return }
            detail = BoardDates.detail(meta,stage:task.stage)
        }
    }
}
