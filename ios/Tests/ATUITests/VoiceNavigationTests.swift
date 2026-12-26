import XCTest
import ATCore
@testable import ATUI

final class VoiceNavigationTests: XCTestCase {
    func testGlobalSearchPreservesIdentifiers() {
        for term in ["q132-device81","Report_01.txt","release 1.3.2"] {
            let action = VoiceNavigationAction.local("请帮我全局搜索 " + term + "。")
            XCTAssertEqual(action?.scope,"all_messages")
            XCTAssertEqual(action?.target,term)
        }
        XCTAssertNil(VoiceNavigationAction.local("全局搜索abc然后发送"))
        for prefix in ["跨会话搜","跨会话搜索","搜索所有会话里的","搜全部消息"] {
            XCTAssertEqual(VoiceNavigationAction.local(prefix + "a-b")?.target,"a-b")
        }
        XCTAssertNil(VoiceNavigationAction.local("搜索所有会话里的abc然后删除"))
    }

    func testDraftOnlyCommands() {
        XCTAssertEqual(VoiceDraftCommand.content("请帮我在助手输入框里填入：Hello, 明天见！"),"Hello, 明天见！")
        XCTAssertEqual(VoiceDraftCommand.content("把收到写到输入框里"),"收到")
        XCTAssertEqual(VoiceDraftCommand.content("填入"),"")
        XCTAssertEqual(VoiceDraftCommand.content("这条不要发送"),"")
        XCTAssertNil(VoiceDraftCommand.content("请整理会议记录"))
        XCTAssertNil(VoiceNavigationAction.quickNavigation("填入打开首页",titles:[],assistants:[]))
    }

    func testSpokenShortcuts() {
        for (words,scope) in [
            ("退回去","back"),
            ("请帮我回到主会话吧","main_chat"),
            ("最近创建的任务","recent_task"),
            ("看看今天完成的任务","today_completed"),
            ("帮我打开研发团队的任务","team_tasks"),
            ("查看官网项目","project_tasks"),
            ("看看执行失败的任务","failed"),
            ("去看下一个审批","next_approval"),
            ("第一条未读消息","first_unread"),
            ("前往根目录","root_folder"),
            ("查看最新的产物","latest_artifact"),
            ("按项目展示","by_project"),
            ("打开最近文件","recent_file"),
            ("切换到状态视图","by_status"),
            ("打开最新回复","latest_reply"),
            ("回到刚才的页面","back"),
            ("前往发送队列","queue"),
            ("清空筛选","reset_board"),
            ("查看哪些助手不在线","offline"),
            ("下一个问题","next_question")
        ] {
            XCTAssertEqual(VoiceNavigationAction.local(words)?.scope,scope,words)
        }
        XCTAssertNil(VoiceNavigationAction.local("不要打开研发团队的任务"))
        XCTAssertNil(VoiceNavigationAction.local("打开昨天的任务然后发送"))
    }

    func testPageCommands() {
        let pages = [
            "首页":"home", "主页":"home", "助手首页":"assistants",
            "团队":"teams", "工作台":"workbench", "我的文件":"files",
            "账号与连接":"account", "待办":"inbox", "待审批":"approvals",
            "助手提醒":"reminders", "未读消息":"unread", "已归档会话":"archived_chats",
            "已归档任务":"archived_tasks", "最近会话":"recent_chat", "会话上下文":"chat_context",
            "待回答":"questions", "发送失败的消息":"failed_messages", "会话列表":"chat_topics",
            "提醒设置":"reminder_settings"
        ]
        for (name, target) in pages {
            for verb in ["跳到", "打开", "前往", "返回", "切换到"] {
                XCTAssertEqual(VoiceNavigationAction.local(verb + name), .init(action:.openPage,target:target), verb + name)
            }
        }
        XCTAssertEqual(VoiceNavigationAction.local("麻烦你帮我打开一下首 页吧！")?.target,"home")
        XCTAssertEqual(VoiceNavigationAction.local("带我去手页！")?.target,"home")
        XCTAssertEqual(VoiceNavigationAction.local("继续对话")?.target,"recent_chat")
        for phrase in ["不要打开首页", "首页改版任务", "打开首页并发送报告", "搜索首页", "归档会话", "删除已归档会话"] {
            XCTAssertNil(VoiceNavigationAction.local(phrase),phrase)
        }
    }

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
        XCTAssertEqual(quick("打开昨天的任务")?.scope,"yesterday")
        for phrase in ["打开另一个任务","帮我删除南湖十景的任务","打开任务看板并发送报告","打开这个任务","打开南湖十景的任务然后分享"] {
            XCTAssertNil(quick(phrase))
        }
    }

    func testCurrentTaskTabsAndSpokenTitle() {
        let titles = ["城市设计原稿 · 审核"]
        func action(_ words:String, current:Bool = true) -> VoiceNavigationAction? {
            VoiceNavigationAction.quickNavigation(words,titles:titles,assistants:[],hasCurrentTask:current)
        }
        XCTAssertEqual(action("打开城市设计原稿这个任务",current:false)?.target,"城市设计原稿")
        for (words,scope) in [("打开拓扑","topology"),("查看任务事件","events"),("切换到概要","overview")] {
            XCTAssertEqual(action(words),VoiceNavigationAction(action:.openTaskView,scope:scope))
            XCTAssertNil(action(words,current:false))
        }
        XCTAssertNil(action("填入打开拓扑"))
        XCTAssertNil(action("打开拓扑并取消任务"))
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
