import XCTest
import ATCore
@testable import ATUI

final class VoiceNavigationTests: XCTestCase {
    func testFixedDestinationsResolveLocally() {
        XCTAssertEqual(VoiceNavigationAction.local("打开文件"), .init(action:.openPage,target:"files"))
        XCTAssertEqual(VoiceNavigationAction.local("  打开产物。 "), .init(action:.openArtifacts))
        XCTAssertEqual(VoiceNavigationAction.local("打开我的产物"), .init(action:.openArtifacts))
        XCTAssertEqual(VoiceNavigationAction.local("打开任务首页"), .init(action:.openTaskBoard))
        XCTAssertEqual(VoiceNavigationAction.local("打开 Agent Teams 助手"), .init(action:.openAssistant,target:"AgentTeams 助手"))
        XCTAssertEqual(VoiceNavigationAction.local("打开我的待办"), .init(action:.openPage,target:"inbox"))
        XCTAssertEqual(VoiceNavigationAction.local("谁@了我？"), .init(action:.openPage,target:"mentions"))
        XCTAssertNil(VoiceNavigationAction.local("打开端侧项目的产物"))
    }

    func testNamesPreferExactMatchAndKeepAmbiguousResults() {
        let labels = ["End Team助手", "End Team · 运维助手", "End Team 助手"]
        let matched = VoiceNavigationAction.matches("end team", in:labels) { [$0.replacingOccurrences(of:"助手",with:"")] }
        XCTAssertEqual(matched, [labels[0],labels[2]])
    }

    func testFastNavigationRequiresKnownDestinations() throws {
        let data = Data(#"{"task_id":"lake","title":"春日南湖十景串剪"}"#.utf8)
        let tasks = TaskRecord.merge([try JSONDecoder().decode(TaskRecord.self,from:data)],workflow:[])
        func quick(_ text:String) -> VoiceNavigationAction? {
            VoiceNavigationAction.quickNavigation(text,tasks:tasks,assistants:["Sample 助手"])
        }
        XCTAssertEqual(quick("帮我进一下任务看板吧")?.action,.openTaskBoard)
        XCTAssertEqual(quick("打开任务")?.action,.openTaskBoard)
        XCTAssertEqual(quick("打开会话文件")?.target,"chat_files")
        XCTAssertEqual(quick("请帮我打开南湖市井的任务。")?.action,.openTask)
        XCTAssertEqual(quick("打开 Sample 助手")?.action,.openAssistant)
        for phrase in ["打开昨天的任务","打开另一个任务","帮我删除南湖十景的任务","打开任务看板并发送报告","打开这个任务","打开南湖十景的任务然后分享"] {
            XCTAssertNil(quick(phrase))
        }
    }

    func testSpokenTaskTitlesAndFollowUp() {
        let titles = ["制作春日南湖十景合集","南湖十景配乐制作","春日南湖短片"]
        for query in ["南湖十景","南湖市井的任务","南湖实景"] {
            XCTAssertEqual(VoiceNavigationAction.taskMatches(query,in:titles) { $0 },Array(titles.prefix(2)))
        }
        XCTAssertEqual(VoiceNavigationAction.taskChoice("配乐那个",titles:titles),1)
        XCTAssertEqual(VoiceNavigationAction.taskChoice("第一个",titles:titles),0)
        XCTAssertEqual(VoiceNavigationAction.taskChoice("打开第2个",titles:titles),1)
        XCTAssertNil(VoiceNavigationAction.taskChoice("南湖",titles:titles))
        XCTAssertNil(VoiceNavigationAction.taskChoice("第四个",titles:titles))
    }

    func testPreviewOnlyOpensUniqueFiles() {
        func file(_ name: String, _ folder: String) -> BrowserFile {
            .workspace(WorkspaceFile(name:name,source:.personal(owner:"qa",folder:[folder])))
        }
        let current = file("周报.pdf","本周")
        let old = file("周报.pdf","上周")
        XCTAssertNil(VoiceFileRequest.uniqueFile("周报.pdf",in:[current,old]))
        XCTAssertEqual(VoiceFileRequest.uniqueFile("本周/周报",in:[current,old]),current)
        XCTAssertEqual(VoiceFileRequest.uniqueFile("周报.pdf",in:[current,file("旧周报.pdf","存档")]),current)
        XCTAssertNil(VoiceFileRequest.uniqueFile("月报",in:[current]))
    }

    func testUnknownControllerActionKeepsTheResponseDecodable() throws {
        let decoder = JSONDecoder()
        let response = Data(#"{"action":"open_inbox","target":"me","scope":"personal"}"#.utf8)
        let action = try decoder.decode(VoiceNavigationAction.self,from:response)
        XCTAssertEqual(action,.init(action:.unrecognized,target:"me",scope:"personal"))
        let unsupported = try decoder.decode(VoiceNavigationAction.self,from:Data(#"{"action":"unsupported"}"#.utf8))
        XCTAssertEqual(unsupported.action,.unsupported)
    }
}
