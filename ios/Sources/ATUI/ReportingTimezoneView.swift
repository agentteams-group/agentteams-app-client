import SwiftUI
import ATCore

struct ReportingTimezoneView: View {
    let api: APIClient
    let session: AccountSession
    @State private var current: ReportingTimezone?
    @State private var selection = ""
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let current {
                Text("当前生效 · \(current.effectiveTimezone)").font(.caption)
                Picker("回复时区", selection: $selection) {
                    Text("跟随实例 (\(current.defaultTimezone))").tag("")
                    ForEach(Set(TimeZone.knownTimeZoneIdentifiers + ["UTC", current.timezone])
                        .subtracting([""]).sorted(), id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                Button("保存") { Task { await sync(selection) } }
                    .disabled(selection == current.timezone)
            } else if failed {
                Button("重新加载") { Task { await sync() } }
            }
            if busy { ProgressView() }
            if failed { Text(current == nil ? "无法读取时区，请检查连接和服务版本" : "保存失败，请重试").foregroundStyle(.red) }
        }
        .disabled(busy)
        .task { await sync() }
    }

    private func sync(_ update: String? = nil) async {
        guard !busy else { return }
        busy = true
        failed = false
        defer { busy = false }
        do {
            let result = try await api.reportingTimezone(session, update: update)
            current = result
            selection = result.timezone
        } catch { failed = !Task.isCancelled }
    }
}
