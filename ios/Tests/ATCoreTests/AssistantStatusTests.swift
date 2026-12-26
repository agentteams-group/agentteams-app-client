import Testing
@testable import ATCore

@Test func offlineShortcutSeparatesSleepFromDisconnection() {
    #expect(offlineAssistantSummary([("A", "Running", nil)]) == "暂无离线助手")
    #expect(offlineAssistantSummary([("B", "Sleeping", nil)]) == "暂无离线助手。休眠中：B")
    let summary = offlineAssistantSummary([
        ("A", "Running", nil), ("B", "Sleeping", nil), ("C", "Running", "Sleeping"),
        ("D", "Running", "Stopped"), ("E", "Failed", nil)
    ])
    #expect(summary == "离线助手：D、E。休眠中：B、C")
}
