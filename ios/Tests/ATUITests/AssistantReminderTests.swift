import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct AssistantReminderTests {
    @Test func reminderCardFromMatrix() throws {
        var room = ChatRoom(id:"!r:s")
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$msg","sender":"@manager:s","origin_server_ts":123,
         "content":{"body":"full","msgtype":"m.text","org.agentteams.assistant_reminder":{
         "requestId":"req","recipient":"@me:s","title":"助手","kind":"daily_digest","card":{
         "version":1,"headline":"Title","preview":"Preview","contextSummary":"Context",
         "sources":[{"label":"bad","url":"javascript:alert(1)"},{"label":"source","url":"https://example.org"}],
         "actions":[{"label":"Review","draft":"check"}]}}}}
        """#.utf8))
        room.ingest([event])
        let message = try #require(room.messages.first)
        #expect(AssistantReminder(message,user:"@other:s") == nil)
        let reminder = try #require(AssistantReminder(message,user:"@me:s"))
        #expect(reminder.preview == "Preview")
        #expect(reminder.title == "Title")
        #expect(reminder.context == "Context")
        #expect(reminder.sources.count == 1)
        #expect(reminder.action?.1 == "check")
    }
}
