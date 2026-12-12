import SwiftUI
import ATCore

struct Workbench: View {
    @Bindable var store: Workspace
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("任务看板").font(.title2)
            TextField("搜索任务、项目、负责人",text:$store.search)
            List(Array(store.tasks.filter { item in
                store.search.isEmpty || ["title","task_id","assigned_to","project_id"].contains { item.text($0).localizedCaseInsensitiveContains(store.search) }
            }.enumerated()),id:\.offset) { _,item in
                HStack {
                    Text(item.text("title")); Spacer()
                    Text(item.text("assigned_to")).foregroundStyle(.secondary)
                    Text(TaskStage(status:item.text("status")).rawValue)
                }.padding(.vertical,7)
            }
        }.padding(24)
    }
}
